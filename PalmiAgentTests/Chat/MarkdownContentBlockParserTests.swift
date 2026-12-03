import XCTest
@testable import PalmiAgent

final class MarkdownContentBlockParserTests: XCTestCase {
    func testSplitsProseAndFencedCodeInSourceOrder() {
        let source = #"""
        运行下面的程序：

        ```py
        print("Hello, Palmi")
        ```

        然后观察输出。
        """#

        XCTAssertEqual(
            MarkdownContentBlockParser.parse(source),
            [
                .markdown("运行下面的程序："),
                .code(
                    CodeBlockContent(
                        language: "python",
                        code: #"print("Hello, Palmi")"#
                    )
                ),
                .markdown("然后观察输出。")
            ]
        )
    }

    func testParsesMultipleCodeBlocksAndNormalizesLanguageAliases() {
        let source = #"""
        ```txt
        alpha
        beta
        ```

        ```js
        const answer = 42;
        ```
        """#

        XCTAssertEqual(
            MarkdownContentBlockParser.parse(source),
            [
                .code(CodeBlockContent(language: "text", code: "alpha\nbeta")),
                .code(
                    CodeBlockContent(
                        language: "javascript",
                        code: "const answer = 42;"
                    )
                )
            ]
        )
    }

    func testParsesTildeFenceAndPreservesUnknownLanguage() {
        let source = """
        ~~~sh
        echo hello
        ~~~

        ~~~brainfuck
        +++.
        ~~~
        """

        let blocks = MarkdownContentBlockParser.parse(source)

        XCTAssertEqual(
            blocks,
            [
                .code(CodeBlockContent(language: "bash", code: "echo hello")),
                .code(CodeBlockContent(language: "brainfuck", code: "+++."))
            ]
        )
        XCTAssertEqual(blocks[0].codeBlock?.displayLanguage, "Shell")
        XCTAssertEqual(blocks[1].codeBlock?.displayLanguage, "Brainfuck")
    }

    func testTreatsUnclosedStreamingFenceAsCodeThroughEndOfInput() {
        let source = #"""
        正在生成：

        ```python
        for value in range(3):
            print(value)
        """#

        XCTAssertEqual(
            MarkdownContentBlockParser.parse(source),
            [
                .markdown("正在生成："),
                .code(
                    CodeBlockContent(
                        language: "python",
                        code: "for value in range(3):\n    print(value)"
                    )
                )
            ]
        )
    }

    func testEmptyStreamingFenceKeepsCodeBlockIdentity() {
        XCTAssertEqual(
            MarkdownContentBlockParser.parse("```python\n"),
            [.code(CodeBlockContent(language: "python", code: ""))]
        )
    }

    func testSplitsProseAndGFMTableWithAlignmentsInSourceOrder() {
        let source = """
        西湖路线如下：

        | 时间 | 停留点 | 看什么 |
        | :--- | :---: | ---: |
        | 0:00 | 断桥 | 白娘子传说 |
        | 0:40 | 孤山 | 西泠印社 |

        祝你散步愉快。
        """

        let expectedTable = MarkdownTableContent(
            headers: ["时间", "停留点", "看什么"],
            alignments: [.leading, .center, .trailing],
            rows: [
                ["0:00", "断桥", "白娘子传说"],
                ["0:40", "孤山", "西泠印社"]
            ],
            rawMarkdown: """
            | 时间 | 停留点 | 看什么 |
            | :--- | :---: | ---: |
            | 0:00 | 断桥 | 白娘子传说 |
            | 0:40 | 孤山 | 西泠印社 |
            """
        )

        XCTAssertEqual(
            MarkdownContentBlockParser.parse(source),
            [
                .markdown("西湖路线如下："),
                .table(expectedTable),
                .markdown("祝你散步愉快。")
            ]
        )
    }

    func testTableParserPreservesEscapedAndBacktickedPipesAndNormalizesRows() {
        let source = """
        | 语法 | 示例 | 说明 |
        | --- | --- | --- |
        | 转义 | a \\| b |
        | 代码 | `x | y` | 忽略内联竖线 | 多余列 |
        """

        let blocks = MarkdownContentBlockParser.parse(source)
        XCTAssertEqual(blocks.count, 1)
        guard case .table(let table) = blocks.first else {
            return XCTFail("Expected a table block")
        }
        XCTAssertEqual(table.rows, [
            ["转义", "a | b", ""],
            ["代码", "`x | y`", "忽略内联竖线"]
        ])
    }

    func testStreamingHeaderOnlyTableAndHorizontalRuleExclusion() {
        let streaming = """
        | 列一 | 列二 |
        | --- | --- |
        """
        let streamingBlocks = MarkdownContentBlockParser.parse(streaming)
        XCTAssertEqual(streamingBlocks.count, 1)
        guard case .table(let streamingTable) = streamingBlocks.first else {
            return XCTFail("Expected streaming table block")
        }
        XCTAssertEqual(streamingTable.headers, ["列一", "列二"])
        XCTAssertTrue(streamingTable.rows.isEmpty)

        let ruleSource = """
        第一段

        ---

        第二段
        """
        let ruleBlocks = MarkdownContentBlockParser.parse(ruleSource)
        XCTAssertTrue(ruleBlocks.allSatisfy {
            if case .table = $0 { return false }
            return true
        })
    }

    func testTableColumnWidthsPreventNarrowWrappingAndExpandCompactTables() {
        let table = MarkdownTableContent(
            headers: ["时间", "停留点", "看什么"],
            alignments: [.leading, .leading, .leading],
            rows: [["0:00", "断桥", "白娘子传说"]],
            rawMarkdown: ""
        )

        let phoneWidths = MarkdownTableCard.columnWidths(for: table, availableWidth: 350)
        XCTAssertEqual(phoneWidths.count, 3)
        XCTAssertGreaterThanOrEqual(phoneWidths[0], 64)
        XCTAssertGreaterThanOrEqual(phoneWidths[1], 70)
        XCTAssertEqual(phoneWidths.reduce(0, +), 350, accuracy: 0.5)
    }
}
