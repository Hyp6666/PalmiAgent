import Foundation
import Python

enum PythonPackageCatalog {
    static let bundleBudgetMB = 250
    static let curatedThirdPartyApproximateMB = 46
    static let stdlibPruneSavingsApproximateMB = 38

    static let supportedImports = [
        "palmi_office",
        "bs4",
        "soupsieve",
        "dateutil",
        "pytz",
        "tzdata",
        "openpyxl",
        "et_xmlfile",
        "tabulate",
        "networkx",
        "sympy",
        "mpmath",
        "tomli",
        "tomli_w",
        "packaging",
        "six",
        "typing_extensions"
    ]

    static let unsupportedExamples = [
        "numpy",
        "pandas",
        "matplotlib",
        "Pillow",
        "requests",
        "pydantic",
        "scipy"
    ]

    static let pinnedDistributions = [
        "beautifulsoup4==4.14.3",
        "et_xmlfile==2.0.0",
        "mpmath==1.3.0",
        "networkx==3.2.1",
        "openpyxl==3.1.5",
        "packaging==26.1",
        "python-dateutil==2.9.0.post0",
        "pytz==2026.1.post1",
        "six==1.17.0",
        "soupsieve==2.8.3",
        "sympy==1.14.0",
        "tabulate==0.9.0",
        "tomli==2.4.1",
        "tomli-w==1.2.0",
        "typing_extensions==4.15.0",
        "tzdata==2026.1"
    ]

    static let supportedImportsSentence = supportedImports.joined(separator: "、")
    static let unsupportedExamplesSentence = unsupportedExamples.joined(separator: "、")
    static let toolingSummary = "Python 运行时资源包体积上限 \(bundleBudgetMB)MB；当前预装第三方包约 \(curatedThirdPartyApproximateMB)MB，仅支持以下 import 名称：\(supportedImportsSentence)。未列出的第三方库一律不可用。"
    static let promptSummary = "只允许使用标准库、内置 `workspace` 模块，以及以下第三方包：\(supportedImportsSentence)。不要假设 \(unsupportedExamplesSentence) 可用，凡是未列出的第三方库都视为不可用。"
    static let capabilitySummary = """
    - 预装第三方包：\(supportedImportsSentence)
    - 未列出的第三方库：不可用（例如 \(unsupportedExamplesSentence)）
    - Python 运行时资源包体积上限：\(bundleBudgetMB)MB；当前第三方包约 \(curatedThirdPartyApproximateMB)MB；构建时会额外裁掉约 \(stdlibPruneSavingsApproximateMB)MB 的 stdlib 测试/IDLE/Tk 目录
    """
    static let runtimeDescription = "CPython 3.14 + curated pure-Python bundle"
}

struct EmbeddedPythonExecutionResult: Sendable {
    let transcript: String
    let runtimeDescription: String
}

/// 专用 CPython 后台执行线程：
/// 1. 彻底脱离主线程，冷启动初始化（Py_InitializeFromConfig）与脚本执行均不阻塞 UI；
/// 2. 固定 2MB 栈空间（高于 GCD 默认 512KB），避免 sympy/bs4/openpyxl 深递归栈溢出；
/// 3. 单线程强亲和性，保证 CPython 解释器、GIL、os.chdir 与 sys.stdout 严格串行无竞态。
private final class PythonWorkerThread: Thread, @unchecked Sendable {
    private let condition = NSCondition()
    private var queue: [() -> Void] = []

    override init() {
        super.init()
        name = "com.palmiagent.python-runtime"
        qualityOfService = .userInitiated
        stackSize = 2 * 1024 * 1024
    }

    override func main() {
        while true {
            var nextJob: (() -> Void)?
            condition.lock()
            while queue.isEmpty {
                condition.wait()
            }
            nextJob = queue.removeFirst()
            condition.unlock()

            autoreleasepool {
                nextJob?()
            }
        }
    }

    func enqueue(_ job: @escaping () -> Void) {
        condition.lock()
        queue.append(job)
        condition.signal()
        condition.unlock()
    }
}

final class EmbeddedPythonRuntime: @unchecked Sendable {
    static let shared = EmbeddedPythonRuntime()

    private static let maxCapturedOutputCharacters = 262_144

    private let fileManager = FileManager.default
    private let pythonTag = "3.14"
    private let runtimeDescription = PythonPackageCatalog.runtimeDescription
    private let workerLock = NSLock()
    private var worker: PythonWorkerThread?

    // 以下状态仅在 PythonWorkerThread 内读写，无跨线程竞态。
    private var initialized = false
    private var cachedSupportRoot: URL?

    private init() {}

    func execute(scriptAt scriptURL: URL, workspaceRoot: URL) async throws -> EmbeddedPythonExecutionResult {
        try Task.checkCancellation()
        return try await runOnWorker {
            try Task.checkCancellation()
            return try self.executeOnWorkerThread(scriptAt: scriptURL, workspaceRoot: workspaceRoot)
        }
    }

    private func runOnWorker<T: Sendable>(
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let thread = ensureWorkerThread()
        return try await withCheckedThrowingContinuation { continuation in
            thread.enqueue {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func ensureWorkerThread() -> PythonWorkerThread {
        workerLock.lock()
        defer { workerLock.unlock() }
        if let worker {
            return worker
        }
        let thread = PythonWorkerThread()
        thread.start()
        worker = thread
        return thread
    }

    private func executeOnWorkerThread(scriptAt scriptURL: URL, workspaceRoot: URL) throws -> EmbeddedPythonExecutionResult {
        let supportRoot = try ensureSupportModules()
        try ensureInitialized(additionalModuleSearchPath: supportRoot.path)

        setenv("PALMI_WORKSPACE_ROOT", workspaceRoot.path, 1)

        let gilState = PyGILState_Ensure()
        defer { PyGILState_Release(gilState) }

        guard let mainModule = PyImport_AddModule("__main__"),
              let globals = PyModule_GetDict(mainModule),
              let runner = PyDict_GetItemString(globals, "__palmi_run_script") else {
            throw AppError.operationFailed("无法读取 Python 运行入口。")
        }

        guard let args = PyTuple_New(4) else {
            throw AppError.operationFailed("无法构建 Python 执行参数。")
        }
        defer { Py_DecRef(args) }

        guard let pyScriptPath = scriptURL.path.withCString({ PyUnicode_FromString($0) }),
              let pyWorkspaceRoot = workspaceRoot.path.withCString({ PyUnicode_FromString($0) }),
              let pySupportRoot = supportRoot.path.withCString({ PyUnicode_FromString($0) }),
              let pyMaxChars = PyLong_FromLong(Self.maxCapturedOutputCharacters) else {
            let failure = fetchPythonErrorDescription() ?? "无法编码 Python 执行参数。"
            throw AppError.operationFailed(failure)
        }

        // PyTuple_SetItem steals references to each item.
        PyTuple_SetItem(args, 0, pyScriptPath)
        PyTuple_SetItem(args, 1, pyWorkspaceRoot)
        PyTuple_SetItem(args, 2, pySupportRoot)
        PyTuple_SetItem(args, 3, pyMaxChars)

        guard let resultTuple = PyObject_CallObject(runner, args) else {
            let failure = fetchPythonErrorDescription() ?? "Python runtime execution failed."
            throw AppError.operationFailed(failure)
        }
        defer { Py_DecRef(resultTuple) }

        guard PyTuple_Size(resultTuple) == 2,
              let transcriptObj = PyTuple_GetItem(resultTuple, 0),
              let errorObj = PyTuple_GetItem(resultTuple, 1) else {
            throw AppError.operationFailed("Python 运行入口返回了无效结果。")
        }

        let transcript = pyString(transcriptObj)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let errorText = pyString(errorObj)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let errorText, !errorText.isEmpty {
            let combined = [transcript, errorText]
                .compactMap { value -> String? in
                    guard let value, !value.isEmpty else { return nil }
                    return value
                }
                .joined(separator: "\n\n")
            throw AppError.operationFailed(combined.isEmpty ? errorText : combined)
        }

        return EmbeddedPythonExecutionResult(
            transcript: transcript?.isEmpty == false ? transcript! : "(脚本已执行，但没有 stdout/stderr 输出)",
            runtimeDescription: runtimeDescription
        )
    }

    private func ensureInitialized(additionalModuleSearchPath: String) throws {
        guard !initialized else { return }

        let resourceRoot = try pythonResourceRoot()
        let stdlibPath = resourceRoot.appendingPathComponent("lib/python\(pythonTag)", isDirectory: true)
        let dynloadPath = stdlibPath.appendingPathComponent("lib-dynload", isDirectory: true)
        let sitePackagesPath = stdlibPath.appendingPathComponent("site-packages", isDirectory: true)

        guard fileManager.fileExists(atPath: stdlibPath.path) else {
            throw AppError.invalidState(
                """
                Python 标准库还没有安装到应用包里。
                请确认 Xcode target 已执行 install-python-runtime 构建脚本。
                期望目录：\(stdlibPath.path)
                """
            )
        }

        setenv("LANG", "\(Locale.current.identifier).UTF-8", 1)

        var preconfig = PyPreConfig()
        PyPreConfig_InitIsolatedConfig(&preconfig)
        preconfig.utf8_mode = 1
        preconfig.configure_locale = 1

        var config = PyConfig()
        PyConfig_InitIsolatedConfig(&config)
        defer { PyConfig_Clear(&config) }

        config.buffered_stdio = 0
        config.write_bytecode = 0
        config.module_search_paths_set = 1
        config.use_environment = 0
        config.install_signal_handlers = 0

        try check(Py_PreInitialize(&preconfig), context: "预初始化 Python")
        try setConfigBytesString(resourceRoot.path, on: &config, field: \.home, context: "设置 PYTHONHOME")
        try setConfigBytesString("palmi-python", on: &config, field: \.program_name, context: "设置 Python program_name")
        try check(PyConfig_Read(&config), context: "读取 Python 配置")

        try appendSearchPath(stdlibPath.path, to: &config)
        try appendSearchPath(dynloadPath.path, to: &config)
        if fileManager.fileExists(atPath: sitePackagesPath.path) {
            try appendSearchPath(sitePackagesPath.path, to: &config)
        }
        try appendSearchPath(additionalModuleSearchPath, to: &config)

        try check(Py_InitializeFromConfig(&config), context: "初始化 Python 解释器")

        // 仅在解释器冷启动时编译一次运行入口函数，后续每次执行直接调用，避免重复解析与污染 sys.path。
        guard PyRun_SimpleStringFlags(Self.runnerDefinitionScript, nil) == 0 else {
            let failure = fetchPythonErrorDescription() ?? "Python runner bootstrap failed."
            throw AppError.operationFailed(failure)
        }

        initialized = true
    }

    private func appendSearchPath(_ path: String, to config: inout PyConfig) throws {
        let wide = try decodeWideString(path)
        defer { PyMem_RawFree(wide) }
        try check(
            PyWideStringList_Append(&config.module_search_paths, wide),
            context: "追加 Python 模块搜索路径：\(path)"
        )
    }

    private func setConfigBytesString(
        _ value: String,
        on config: inout PyConfig,
        field: WritableKeyPath<PyConfig, UnsafeMutablePointer<wchar_t>?>,
        context: String
    ) throws {
        try withUnsafeMutablePointer(to: &config) { configPointer in
            try withCString(value) { cString in
                let status = withUnsafeMutablePointer(to: &configPointer.pointee[keyPath: field]) { fieldPointer in
                    PyConfig_SetBytesString(configPointer, fieldPointer, cString)
                }
                try check(status, context: context)
            }
        }
    }

    private func pythonResourceRoot() throws -> URL {
        guard let resourceRoot = Bundle.main.resourceURL?.appendingPathComponent("python", isDirectory: true) else {
            throw AppError.invalidState("无法定位应用资源目录。")
        }
        return resourceRoot
    }

    private func ensureSupportModules() throws -> URL {
        if let cachedSupportRoot,
           fileManager.fileExists(atPath: cachedSupportRoot.appendingPathComponent("workspace.py").path) {
            return cachedSupportRoot
        }

        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("PalmiPythonSupport", isDirectory: true)
        try fileManager.createDirectory(at: baseURL, withIntermediateDirectories: true)

        let workspaceModuleURL = baseURL.appendingPathComponent("workspace.py")
        let currentSource = (try? String(contentsOf: workspaceModuleURL, encoding: .utf8)) ?? ""
        if currentSource != workspaceModuleSource {
            try workspaceModuleSource.write(to: workspaceModuleURL, atomically: true, encoding: .utf8)
        }

        cachedSupportRoot = baseURL
        return baseURL
    }

    private static let runnerDefinitionScript = #"""
import io
import os
import runpy
import sys
import traceback


class _PalmiBoundedStream(io.TextIOBase):
    def __init__(self, limit: int):
        self._limit = max(1024, int(limit))
        self._chunks = []
        self._length = 0
        self._truncated = False

    def write(self, s):
        if not isinstance(s, str):
            s = str(s)
        n = len(s)
        if n == 0:
            return 0
        if not self._truncated:
            remaining = self._limit - self._length
            if remaining > 0:
                if n <= remaining:
                    self._chunks.append(s)
                    self._length += n
                else:
                    self._chunks.append(s[:remaining])
                    self._length += remaining
                    self._truncated = True
            else:
                self._truncated = True
        return n

    def flush(self):
        return None

    def getvalue(self) -> str:
        text = "".join(self._chunks)
        if self._truncated:
            text += "\n... (输出过长，已截断)"
        return text


def __palmi_run_script(script_path: str, workspace_root: str, support_root: str, max_chars: int):
    stdout_buf = _PalmiBoundedStream(max_chars)
    stderr_buf = _PalmiBoundedStream(max_chars)
    prev_stdout = sys.stdout
    prev_stderr = sys.stderr
    prev_path = list(sys.path)
    error_text = ""

    try:
        sys.stdout = stdout_buf
        sys.stderr = stderr_buf
        os.environ["PALMI_WORKSPACE_ROOT"] = workspace_root
        os.chdir(workspace_root)
        if support_root not in sys.path:
            sys.path.insert(0, support_root)
        if workspace_root not in sys.path:
            sys.path.insert(0, workspace_root)
        runpy.run_path(script_path, run_name="__main__")
    except SystemExit as exc:
        code = exc.code if exc.code is not None else 0
        if code not in (0, ""):
            traceback.print_exc()
            error_text = stderr_buf.getvalue() or f"SystemExit: {code}"
    except Exception:
        traceback.print_exc()
        error_text = stderr_buf.getvalue() or traceback.format_exc()
    finally:
        stdout_text = stdout_buf.getvalue()
        stderr_text = stderr_buf.getvalue()
        transcript = stdout_text + (stderr_text if stderr_text else "")
        sys.stdout = prev_stdout
        sys.stderr = prev_stderr
        sys.path[:] = prev_path

    return (transcript, error_text)
"""#

    private func pyString(_ object: UnsafeMutablePointer<PyObject>) -> String? {
        guard let utf8 = PyUnicode_AsUTF8(object) else {
            return nil
        }
        return String(cString: utf8)
    }

    private func pyObjectDescription(_ object: UnsafeMutablePointer<PyObject>) -> String? {
        guard let stringObject = PyObject_Str(object) else {
            return nil
        }
        defer { Py_DecRef(stringObject) }
        return pyString(stringObject)
    }

    private func fetchPythonErrorDescription() -> String? {
        guard PyErr_Occurred() != nil else {
            return nil
        }

        var type: UnsafeMutablePointer<PyObject>?
        var value: UnsafeMutablePointer<PyObject>?
        var traceback: UnsafeMutablePointer<PyObject>?
        PyErr_Fetch(&type, &value, &traceback)
        PyErr_NormalizeException(&type, &value, &traceback)
        defer {
            if let type { Py_DecRef(type) }
            if let value { Py_DecRef(value) }
            if let traceback { Py_DecRef(traceback) }
        }

        if let valueDescription = value.flatMap(pyObjectDescription), !valueDescription.isEmpty {
            return valueDescription
        }
        if let typeDescription = type.flatMap(pyObjectDescription), !typeDescription.isEmpty {
            return typeDescription
        }
        PyErr_Clear()
        return "Python runtime bootstrap failed."
    }

    private func decodeWideString(_ string: String) throws -> UnsafeMutablePointer<wchar_t> {
        try string.withCString { cString in
            guard let decoded = Py_DecodeLocale(cString, nil) else {
                throw AppError.operationFailed("无法把路径转换为 Python 宽字符：\(string)")
            }
            return decoded
        }
    }

    private func withCString<T>(_ string: String, _ body: (UnsafePointer<CChar>) throws -> T) throws -> T {
        try string.withCString(body)
    }

    private func check(_ status: PyStatus, context: String) throws {
        if PyStatus_Exception(status) != 0 {
            let message = status.err_msg.map { String(cString: $0) } ?? "未知错误"
            throw AppError.operationFailed("\(context)失败：\(message)")
        }
    }

    private let workspaceModuleSource = #"""
from __future__ import annotations

import os
import shutil
from pathlib import Path


def _root() -> Path:
    raw = os.environ.get("PALMI_WORKSPACE_ROOT")
    if not raw:
        raise RuntimeError("PALMI_WORKSPACE_ROOT is not set")
    root = Path(raw).expanduser().resolve()
    root.mkdir(parents=True, exist_ok=True)
    return root


def _resolve(path: str = ".") -> Path:
    root = _root()
    if path in ("", "."):
        return root
    target = (root / path).resolve()
    target.relative_to(root)
    return target


def pwd() -> str:
    return str(_root())


def exists(path: str) -> bool:
    return _resolve(path).exists()


def readText(path: str) -> str:
    return _resolve(path).read_text(encoding="utf-8")


read_text = readText


def writeText(path: str, text: str) -> str:
    target = _resolve(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(str(text), encoding="utf-8")
    return str(target)


write_text = writeText


def appendText(path: str, text: str) -> str:
    target = _resolve(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    with target.open("a", encoding="utf-8") as handle:
        handle.write(str(text))
    return str(target)


append_text = appendText


def listFiles(path: str = ".") -> list[str]:
    return sorted(item.name for item in _resolve(path).iterdir())


list_files = listFiles


def listTree(path: str = ".") -> str:
    root = _resolve(path)
    lines: list[str] = []
    for child in sorted(root.rglob("*")):
        relative = child.relative_to(root)
        suffix = "/" if child.is_dir() else ""
        lines.append(f"{relative}{suffix}")
    return "\n".join(lines)


list_tree = listTree


def makeDirectory(path: str) -> str:
    target = _resolve(path)
    target.mkdir(parents=True, exist_ok=True)
    return str(target)


make_directory = makeDirectory


def removeItem(path: str) -> None:
    target = _resolve(path)
    if target.is_dir():
        shutil.rmtree(target)
    elif target.exists():
        target.unlink()
    else:
        raise FileNotFoundError(path)


remove_item = removeItem
"""#
}
