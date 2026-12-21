import AppKit
import Testing
@testable import Compositor

@MainActor
struct FilterMenuTests {
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "FilterMenuTests-\(UUID())"))
    }

    @Test func bothMenusRememberTheSameChoices() {
        let settings = FilterMenuSettings(defaults: defaults)
        defer { settings.showAll() }
        let groups = settings.visibleGroups
        #expect(groups.count == 2)
        #expect(groups.first == AdjustmentKind.filters.compactMap(\.filterKind))
        #expect(Set(groups.joined()) == Set(FilterKind.allCases.filter(\.repeatsAsLastFilter)))
        #expect(settings.visibleAdjustments == AdjustmentKind.filters)

        settings.setVisible(false, for: .bloomGlow)
        settings.setVisible(false, for: .retroPrint)
        let reopened = FilterMenuSettings(defaults: defaults)
        #expect(reopened.visibleGroups == groups.map { $0.filter { $0 != .bloomGlow && $0 != .retroPrint } })
        #expect(reopened.visibleAdjustments == AdjustmentKind.filters.filter { $0 != .bloomGlow })
        reopened.setVisible(true, for: .bloomGlow)
        #expect(reopened.hidden == [.retroPrint])
        #expect(reopened.visibleAdjustments == AdjustmentKind.filters)
        reopened.showAll()
        #expect(FilterMenuSettings(defaults: defaults).visibleGroups == groups)
    }

    @Test func hidingEverythingKeepsEveryCommandWithItsUsualAvailability() {
        let settings = FilterMenuSettings(defaults: defaults)
        defer { settings.showAll() }
        let filters = settings.visibleGroups.flatMap { $0 }
        for kind in filters { settings.setVisible(false, for: kind) }
        let session = EditorSession()
        session.createDocument(width: 24, height: 24, emptyLayer: true)
        let entries = CommandPaletteMenu.entries(in: NSMenu(), skipping: [], for: session, filters: settings)
        #expect(Set(entries.map(\.title)).count == filters.count + AdjustmentKind.filters.count)
        let filterMenu = L10n.string("Filter")
        let layerMenu = L10n.string("Layer")
        let newAdjustment = L10n.string("New Adjustment Layer")
        // A blank layer accepts Vignette but has no pixels to blur. New adjustment layers are still allowed.
        #expect(entries.first { $0.title == "\(filterMenu) › \(FilterKind.vignette.localizedName)…" }?.isEnabled == true)
        #expect(entries.first { $0.title == "\(filterMenu) › \(FilterKind.gaussianBlur.localizedName)…" }?.isEnabled == false)
        #expect(entries.first { $0.title == "\(layerMenu) › \(newAdjustment) › \(AdjustmentKind.gaussianBlur.localizedName)…" }?.isEnabled == true)
    }

    @Test func emptyGroupsLeaveNoDivider() {
        let settings = FilterMenuSettings(defaults: defaults)
        defer { settings.showAll() }
        for filter in FilterMenuSettings.layerFilters { settings.setVisible(false, for: filter) }
        #expect(settings.visibleGroups == [FilterMenuSettings.otherFilters])
        #expect(settings.visibleAdjustments.isEmpty)
        for filter in FilterMenuSettings.otherFilters { settings.setVisible(false, for: filter) }
        #expect(settings.visibleGroups.isEmpty)
        settings.setVisible(true, for: .gaussianBlur)
        #expect(settings.visibleGroups == [[.gaussianBlur]])
        #expect(settings.visibleAdjustments == [.gaussianBlur])
    }

    @Test func searchStillRunsHiddenFiltersAndCreatesEditableLayers() async throws {
        let settings = FilterMenuSettings(defaults: defaults)
        defer { settings.showAll() }
        settings.setVisible(false, for: .gaussianBlur)
        settings.setVisible(false, for: .retroPrint)
        let session = EditorSession()
        func entries() -> [CommandPaletteEntry] {
            CommandPaletteMenu.entries(in: NSMenu(), skipping: [], for: session, filters: settings)
        }
        #expect(entries().count == 3)
        #expect(entries().allSatisfy { !$0.isEnabled })
        session.createDocument(width: 24, height: 24, emptyLayer: true, background: CGColor(gray: 0.5, alpha: 1))
        let matches = CommandPaletteSearch.rank(entries(), query: FilterKind.gaussianBlur.localizedName)
        #expect(matches.map(\.title) == [
            "\(L10n.string("Filter")) › \(FilterKind.gaussianBlur.localizedName)…",
            "\(L10n.string("Layer")) › \(L10n.string("New Adjustment Layer")) › \(AdjustmentKind.gaussianBlur.localizedName)…",
        ])
        #expect(matches.allSatisfy { $0.isEnabled })
        try #require(matches.first).perform()
        #expect(session.filterEdit?.kind == .gaussianBlur)
        session.cancelFilter()
        session.lastFilter = .gaussianBlur
        #expect(session.canRepeatLastFilter)
        try #require(matches.last).perform()
        let id = try #require(session.adjustmentEditingID)
        await session.beginAdjustmentEditing(id)
        #expect(session.filterEdit?.kind == .gaussianBlur)
        session.finishAdjustmentEditing(commit: true)
        #expect(session.activeLayer?.adjustment?.kind == .gaussianBlur)
    }

    @Test func searchDoesNotDuplicateAnItemWhileMenusRefresh() {
        let settings = FilterMenuSettings(defaults: defaults)
        defer { settings.showAll() }
        settings.setVisible(false, for: .retroPrint)
        let bar = NSMenu()
        bar.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = NSMenu()
        let menu = NSMenu()
        let filterMenu = L10n.string("Filter")
        bar.addItem(withTitle: filterMenu, action: nil, keyEquivalent: "").submenu = menu
        menu.addItem(withTitle: "\(FilterKind.retroPrint.localizedName)…", action: nil, keyEquivalent: "")
        let session = EditorSession()
        let entries = CommandPaletteMenu.entries(in: bar, skipping: [], for: session, filters: settings)
        #expect(entries.map(\.title) == ["\(filterMenu) › \(FilterKind.retroPrint.localizedName)…"])
        #expect(CommandPaletteMenu.entries(in: bar, skipping: [filterMenu], for: session, filters: settings).isEmpty)
    }
}
