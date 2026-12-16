import SwiftUI
import UIKit

/// Content identifiers are independent of build numbers, so patch builds do not repeat an announcement.
enum ReleaseNotesCatalog {
    struct Edition {
        let version: String
        let featuredItems: [(item: String, image: String)]
        let listedItems: [String]
        let hasHeadlines: Bool

        var title: String { ReleaseNotesCatalog.title(for: version) }
    }

    static let current = Edition(
        version: "26.12",
        featuredItems: [
            ("face", "ReleaseNotes2612Face"),
            ("replies", "ReleaseNotes2612Replies"),
            ("quote", "ReleaseNotes2612Quote"),
            ("branch", "ReleaseNotes2612Branch"),
            ("documents", "ReleaseNotes2612Documents")
        ],
        listedItems: ["share", "drafts", "shortcuts", "fixes"],
        hasHeadlines: true
    )
    static let release2611 = Edition(
        version: "26.11",
        featuredItems: [
            ("interactive", "ReleaseNotes2611Play"),
            ("replies", "ReleaseNotes2611Results"),
            ("browser", "ReleaseNotes2611Browser"),
            ("models", "ReleaseNotes2611Models")
        ],
        listedItems: ["continued", "chat", "interface", "files", "background", "bionic", "languages", "navigation", "darkMode"],
        hasHeadlines: false
    )
    static let currentID = "release-\(current.version)"
    static let repositoryURL = URL(string: "https://github.com/Hyp6666/PalmiAgent")!
    static let acknowledgedKey = "palmi.release-notes.acknowledged"
    static func title(for version: String) -> String {
        let legacyVersions = ["1.0.0", "1.0.1", "26.7", "26.8", "26.9"]
        return "\(legacyVersions.contains(version) ? "PalmiAgent" : "Palmi") \(version)"
    }

    static let history = ["26.10", "26.9", "26.8", "26.7", "1.0.1", "1.0.0"]
}

struct BionicIntroductionContent: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(PalmiL10n.tr("bionic.introduction.title")).font(.title.bold())
            ForEach(["origin", "create", "life", "cost", "closing"], id: \.self) { section in
                VStack(alignment: .leading, spacing: 12) {
                    if section != "origin" {
                        Text(PalmiL10n.tr("bionic.introduction.\(section).title")).font(.title3.bold())
                    }
                    Text(sectionBody(section))
                        .font(.body).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func sectionBody(_ section: String) -> AttributedString {
        let content = PalmiL10n.tr("bionic.introduction.\(section)")
        guard section == "cost",
              let linkedContent = try? AttributedString(
                markdown: content,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
              ) else { return AttributedString(content) }
        return linkedContent
    }
}

struct BionicIntroductionScreen: View {
    var body: some View {
        ScrollView {
            BionicIntroductionContent().frame(maxWidth: 680, alignment: .leading)
                .padding(24).frame(maxWidth: .infinity)
        }
        .navigationTitle(PalmiL10n.tr("bionic.introduction.shortTitle"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CurrentReleaseNotesScreen: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ReleaseNotesCatalog.acknowledgedKey) private var acknowledged = ""
    var edition = ReleaseNotesCatalog.current
    var onClose: (() -> Void)? = nil
    @State var selectedPage = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(edition.title).font(.largeTitle.bold())
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { links }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { links }
                }
                .font(.subheadline)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            TabView(selection: $selectedPage) {
                ForEach(edition.featuredItems.indices, id: \.self) { index in
                    let feature = edition.featuredItems[index]
                    let key = "updates.\(edition.version).\(feature.item)"
                    page {
                        if edition.hasHeadlines {
                            let headline = PalmiL10n.tr(key + ".title")
                            ReleasePoster(name: feature.image, headline: headline)
                                .frame(maxWidth: .infinity, maxHeight: 340)
                            Text(headline).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        } else {
                            posterImage(feature.image)
                                .frame(maxWidth: .infinity, maxHeight: 340)
                                .accessibilityHidden(true)
                        }
                        Text(PalmiL10n.tr(key))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .tag(index)
                }
                page {
                    Text(PalmiL10n.tr("updates.more.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(edition.listedItems, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(PalmiL10n.tr("updates.\(edition.version).\(item)"))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .tag(edition.featuredItems.count)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .frame(maxWidth: 680, alignment: .leading)
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                ReleasePageControl(count: edition.featuredItems.count + 1, selection: $selectedPage)
                    .frame(height: 44)
                Button {
                    if let onClose { onClose() } else { dismiss() }
                } label: {
                    Text(PalmiL10n.tr("updates.dismiss"))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .background(.bar)
            }
            .background(.background)
        }
        .onAppear {
            if edition.version == ReleaseNotesCatalog.current.version {
                acknowledged = ReleaseNotesCatalog.currentID
            }
        }
        .navigationTitle(PalmiL10n.tr("updates.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func page<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder private var links: some View {
        Link(destination: ReleaseNotesCatalog.repositoryURL) {
            Label {
                Text(verbatim: "Hyp6666/PalmiAgent")
            } icon: {
                Image("GitHubMark").resizable().scaledToFit().frame(width: 16, height: 16)
            }
        }
        Link(destination: ReleaseNotesCatalog.repositoryURL.appending(path: "releases/tag/v\(edition.version)")) {
            Label(PalmiL10n.tr("updates.link.release"), systemImage: "tag")
        }
    }
}

private struct ReleasePageControl: UIViewRepresentable {
    let count: Int
    @Binding var selection: Int

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.pageIndicatorTintColor = .tertiaryLabel
        control.currentPageIndicatorTintColor = .label
        control.addAction(UIAction { [binding = $selection] action in
            if let sender = action.sender as? UIPageControl {
                binding.wrappedValue = sender.currentPage
            }
        }, for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UIPageControl, context: Context) {
        control.semanticContentAttribute = context.environment.layoutDirection == .rightToLeft
            ? .forceRightToLeft : .forceLeftToRight
        control.numberOfPages = count
        control.currentPage = selection
    }
}

private func posterImage(_ name: String) -> some View {
    Image(name).resizable().scaledToFit().clipShape(.rect(cornerRadius: 16))
}

private struct ReleasePoster: View {
    let name: String
    let headline: String
    @State private var expanded = false

    var body: some View {
        Button { expanded = true } label: {
            posterImage(name)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.callout.bold()).foregroundStyle(.primary)
                        .padding(8).background(.regularMaterial, in: .circle).padding(6)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(headline)
        .accessibilityHint(PalmiL10n.tr("ui.expand"))
        .fullScreenCover(isPresented: $expanded) {
            NavigationStack {
                PosterZoomView(name: name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(PalmiL10n.tr("common.close")) { expanded = false }
                        }
                    }
            }
        }
    }
}

private struct PosterZoomView: UIViewRepresentable {
    let name: String

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.imageView.image = UIImage(named: name)
        view.imageView.contentMode = .scaleAspectFit
        view.addSubview(view.imageView)
        view.delegate = view
        view.maximumZoomScale = 6
        view.contentInsetAdjustmentBehavior = .never
        return view
    }

    func updateUIView(_ uiView: ZoomScrollView, context: Context) {}

    final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
        let imageView = UIImageView()
        private var viewport: CGSize = .zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != viewport, let image = imageView.image else { return }
            viewport = bounds.size
            zoomScale = 1
            let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
            imageView.frame = CGRect(origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
            contentSize = imageView.frame.size
            centerPoster()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPoster() }

        private func centerPoster() {
            imageView.center = CGPoint(x: max(bounds.width, contentSize.width) / 2,
                                       y: max(bounds.height, contentSize.height) / 2)
        }
    }
}

struct Release2610Content: View {
    @State private var showsIntroduction = false
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Palmi 26.10").font(.largeTitle.bold())
            releaseSection("bionic", items: ["characters", "conversations", "plans"], introductionHelp: true)
            releaseSection("models", items: ["oauth", "images"])
            releaseSection("neo", items: ["timeline", "details"])
            releaseSection("interaction", items: ["settings", "unread"])
            Divider()
            Text(PalmiL10n.tr("updates.modelUsageNote"))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showsIntroduction) {
            NavigationStack {
                BionicIntroductionScreen().toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(PalmiL10n.tr("common.done")) { showsIntroduction = false }
                    }
                }
            }
        }
    }

    private func releaseSection(_ section: String, items: [String], introductionHelp: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(PalmiL10n.tr("updates.\(section).title")).font(.title2.bold())
                if introductionHelp {
                    Button { showsIntroduction = true } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .frame(minWidth: 36, minHeight: 36).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(PalmiL10n.tr("bionic.introduction.shortTitle"))
                    .accessibilityIdentifier("updates.bionic.introduction")
                }
            }
            ForEach(items, id: \.self) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(PalmiL10n.tr("updates.\(section).\(item).title")).font(.headline)
                    Text(PalmiL10n.tr("updates.\(section).\(item).body"))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

}

struct ReleaseNotesHistoryScreen: View {
    var body: some View {
        List {
            NavigationLink(ReleaseNotesCatalog.current.title) {
                CurrentReleaseNotesScreen()
            }
            Section(PalmiL10n.tr("updates.history")) {
                NavigationLink(ReleaseNotesCatalog.release2611.title) {
                    CurrentReleaseNotesScreen(edition: ReleaseNotesCatalog.release2611)
                }
                ForEach(ReleaseNotesCatalog.history, id: \.self) { version in
                    NavigationLink(ReleaseNotesCatalog.title(for: version)) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                if version == "26.10" {
                                    Release2610Content()
                                } else {
                                    Text(ReleaseNotesCatalog.title(for: version)).font(.largeTitle.bold())
                                    Text(PalmiL10n.tr("updates.history.\(version)"))
                                        .lineSpacing(5).textSelection(.enabled)
                                }
                                if let url = URL(string: "https://github.com/Hyp6666/PalmiAgent/releases/tag/v\(version)") {
                                    Link(PalmiL10n.tr("updates.source"), destination: url)
                                }
                            }
                            .frame(maxWidth: 680, alignment: .leading).padding(24).frame(maxWidth: .infinity)
                        }
                        .navigationTitle(ReleaseNotesCatalog.title(for: version)).navigationBarTitleDisplayMode(.inline)
                    }
                }
            }
        }
        .navigationTitle(PalmiL10n.tr("updates.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
