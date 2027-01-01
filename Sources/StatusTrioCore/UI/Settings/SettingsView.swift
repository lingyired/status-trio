import AppKit
import Combine
import SwiftUI

/// Human-centered, multi-column settings window matching modern macOS standards.
struct SettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Drives the restrained, unemphasized selection colour while the window is
    /// not key.
    @Environment(\.controlActiveState) private var controlActiveState
    @ObservedObject var store: SettingsStore
    /// A plain reference: the sections below observe the exact store slices
    /// they render, so a status publish does not invalidate the whole window.
    let statusStore: SystemStatusStore
    @ObservedObject var localization: Localization
    /// Drives the live centre-slot source in the previews. `nil` in tests and
    /// guides that do not carry the app's controller.
    var inputSourceController: InputSourceController? = nil
    var globalShortcutController: GlobalShortcutController? = nil
    var chargeToFullNow: ChargeToFullNowController? = nil
    /// Legacy macOS 13-15 charge limit.
    var legacyChargeLimit: LegacyChargeLimitController? = nil
    let onShowIconGuide: () -> Void
    /// Returns the tab the window controller wants to reveal, if any. The
    /// controller stores the request because the first presentation can post
    /// its notification before SwiftUI has subscribed.
    var consumePendingSection: () -> Section? = { nil }
    /// Returns the queued instance without clearing it, so the page that owns
    /// the id can consume it and the other instance page leaves it alone.
    var peekPendingMenuBarInstanceID: () -> UUID? = { nil }
    /// The instance to select when the menu-bar instances tab opens.
    var consumePendingMenuBarInstance: () -> UUID? = { nil }
    /// Snaps the Settings window back to its default size so responsive
    /// layouts can be checked at a known width.
    var onResetWindowSize: () -> Void = {}

    @StateObject private var navigation = SettingsNavigationModel()
    /// Live text of the sidebar search field. While it is non-empty the sidebar
    /// shows matching settings instead of the normal folder navigation.
    @State private var searchText = ""
    @State private var searchSession = SettingsSearchIndex.Session()
    /// Carries the sidebar search's deep-scroll target. The sidebar and the
    /// detail pages share it through the environment; each page scrolls only
    /// the anchors it owns.
    @StateObject private var searchReveal = SettingsSearchReveal()
    /// Kept above the category switch so leaving General does not discard undo or preview.
    @StateObject private var transferSession: SettingsTransferSession

    init(
        store: SettingsStore,
        statusStore: SystemStatusStore,
        localization: Localization,
        inputSourceController: InputSourceController? = nil,
        globalShortcutController: GlobalShortcutController? = nil,
        chargeToFullNow: ChargeToFullNowController? = nil,
        legacyChargeLimit: LegacyChargeLimitController? = nil,
        onShowIconGuide: @escaping () -> Void,
        consumePendingSection: @escaping () -> Section? = { nil },
        peekPendingMenuBarInstanceID: @escaping () -> UUID? = { nil },
        consumePendingMenuBarInstance: @escaping () -> UUID? = { nil },
        onResetWindowSize: @escaping () -> Void = {}
    ) {
        self.store = store
        self.statusStore = statusStore
        self.localization = localization
        self.inputSourceController = inputSourceController
        self.globalShortcutController = globalShortcutController
        self.chargeToFullNow = chargeToFullNow
        self.legacyChargeLimit = legacyChargeLimit
        self.onShowIconGuide = onShowIconGuide
        self.consumePendingSection = consumePendingSection
        self.peekPendingMenuBarInstanceID = peekPendingMenuBarInstanceID
        self.consumePendingMenuBarInstance = consumePendingMenuBarInstance
        self.onResetWindowSize = onResetWindowSize
        _transferSession = StateObject(wrappedValue: SettingsTransferSession(store: store, localization: localization))
    }
    /// The live system appearance, so the menu bar preview starts in the same
    /// light/dark mode as the real menu bar instead of always opening dark.
    @Environment(\.colorScheme) private var systemColorScheme
    /// `nil` means "follow the live system appearance". It only becomes a value
    /// after the user taps the preview card's dark/light toggle, so that manual
    /// choice overrides the system for the rest of the window's lifetime.
    @State private var previewOverrideIsDark: Bool?

    enum Section: String, CaseIterable, Identifiable {
        case appIcon
        case dock
        case battery
        case keepAwake
        case network
        case bluetooth
        case audio
        case brightness
        case monitor
        case collection
        case colors
        case popover
        case general
        case menuBarInstances
        case menuBarGroups
        case about

        var id: String { rawValue }

        /// The mark the sidebar tile carries.
        ///
        /// Bluetooth has no SF Symbol on any release, so its tile draws the
        /// rune. Audio borrows the speaker the Audio page's own rows use, so
        /// the sidebar and the page it opens agree on one glyph.
        var glyph: SettingsGlyph {
            switch self {
            case .appIcon: return .symbol("macwindow.on.rectangle")
            case .dock: return .symbol("dock.rectangle")
            case .battery: return .symbol(SymbolFallback.name("battery.100percent", "battery.100"))
            case .keepAwake: return .symbol("square.grid.2x2.fill")
            case .network: return .symbol("wifi")
            case .bluetooth: return .bluetoothRune
            case .audio:   return .symbol("speaker.wave.3.fill")
            case .brightness: return .symbol(SymbolFallback.name("sun.max.fill", "sun.max"))
            case .monitor: return .symbol(SymbolFallback.name("gauge.with.dots.needle.bottom.50percent", "gauge"))
            case .collection: return .symbol(SymbolFallback.name("slider.horizontal.3", "gauge"))
            case .colors: return .symbol("paintpalette.fill")
            case .popover: return .symbol("list.bullet.rectangle")
            case .general: return .symbol("gearshape.fill")
            case .menuBarInstances: return .symbol("menubar.rectangle")
            case .menuBarGroups: return .symbol("rectangle.3.group")
            case .about:   return .symbol("info.circle.fill")
            }
        }

        /// The tile colour for the coloured sidebar icon, matching the old
        /// System-Settings-style sidebar (one hue per category).
        var tint: Color {
            switch self {
            case .appIcon: return .indigo
            case .dock: return .blue
            case .battery: return .green
            case .keepAwake: return .indigo
            case .network: return .blue
            case .bluetooth: return .blue
            case .audio:   return .cyan
            case .brightness: return .orange
            case .monitor: return .teal
            case .collection: return .teal
            case .colors: return .pink
            case .popover: return .purple
            case .general: return .gray
            case .menuBarInstances: return .teal
            case .menuBarGroups: return .teal
            case .about:   return .orange
            }
        }

        @MainActor
        func title(_ localization: Localization) -> String {
            switch self {
            case .appIcon: return localization.string(.settingsTabAppIcon)
            case .dock: return localization.string(.settingsTabDock)
            case .battery: return localization.string(.settingsTabBattery)
            case .keepAwake: return localization.string(.settingsPopupOrderQuickActions)
            case .network: return localization.string(.settingsTabNetwork)
            case .bluetooth: return localization.string(.settingsTabBluetooth)
            case .audio:   return localization.string(.settingsTabAudio)
            case .brightness: return localization.string(.settingsTabBrightness)
            case .monitor: return localization.string(.settingsTabMonitor)
            case .collection: return localization.string(.settingsTabCollection)
            case .colors: return localization.string(.settingsTabColors)
            case .popover: return localization.string(.settingsTabPanel)
            case .general: return localization.string(.settingsPageGeneral)
            case .menuBarInstances: return localization.string(.settingsTabMenuBarInstances)
            case .menuBarGroups: return localization.string(.settingsTabMenuBarGroups)
            case .about:   return localization.string(.settingsTabAbout)
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: Self.sidebarWidth)
                .background(SidebarMaterial())

            Divider()

            detail
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .environmentObject(localization)
        .environment(\.settingsSearchReveal, searchReveal.current)
        .onAppear { applyRequestedSectionIfAvailable() }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSelectSection)) { _ in
            applyRequestedSectionIfAvailable()
        }
    }

    private func applyRequestedSectionIfAvailable() {
        guard let section = consumePendingSection() else { return }
        // A window-controller route (including a ring-instance deep link) owns
        // the destination; a stale sidebar-search target must not reselect the
        // main icon after the instance page appears.
        searchReveal.clear()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: SettingsSidebarMetrics.expandAnimationDuration)) {
            navigation.apply(section: section)
        }
    }

    /// Moves the selection and opens the page's folder. Kept as a thin animated
    /// wrapper so the sidebar buttons and the model stay decoupled.
    private func select(_ item: SettingsSidebarItem) {
        searchReveal.clear()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: SettingsSidebarMetrics.expandAnimationDuration)) {
            navigation.select(item)
        }
    }

    /// Expands or collapses one folder without changing the page.
    private func toggleGroup(_ group: SettingsSidebarGroup) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: SettingsSidebarMetrics.expandAnimationDuration)) {
            navigation.toggle(group)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            // Breathing space below the traffic lights stays fixed; only the
            // functional content below it scrolls.
            Color.clear.frame(height: SettingsSidebarMetrics.topInset)

            searchField
                .padding(.horizontal, SettingsSidebarMetrics.horizontalPadding)
                .padding(.bottom, SettingsSidebarMetrics.searchFieldBottomPadding)

            if isSearching {
                searchResultsList
            } else {
                folderContent
            }
        }
    }

    /// The normal folder navigation: scrolling folders, the separator hairline,
    /// and the pinned app-wide group.
    @ViewBuilder
    private var folderContent: some View {
        // The status/device/monitoring folders scroll so a long expanded
        // folder can never clip the traffic-light header, and the current
        // page is kept in view.
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SettingsSidebarMetrics.categoryGroupSpacing) {
                    ForEach(SettingsSidebarGroup.scrollingGroups) { group in
                        groupBlock(group)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsSidebarMetrics.horizontalPadding)
                .padding(.bottom, 6)
            }
            .onAppear { revealSelection(proxy, animated: false) }
            // macOS 13-compatible single-parameter onChange closures.
            .onChange(of: navigation.selectedSection) { _ in revealSelection(proxy) }
        }

        // Subtle system hairline between the scrolling folders and the
        // pinned app-wide group.
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1 / max(NSScreen.main?.backingScaleFactor ?? 2, 1))
            .opacity(0.6)
            .padding(.horizontal, SettingsSidebarMetrics.groupSeparatorInset)

        // The panel and app-wide pages are pinned as plain rows, exactly
        // like the old fixed footer: they never scroll and cannot be
        // collapsed.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(SettingsSidebarGroup.pinnedGroup.items) { item in
                pinnedRow(item)
            }
        }
        .padding(.horizontal, SettingsSidebarMetrics.horizontalPadding)
        .padding(.vertical, SettingsSidebarMetrics.pinnedGroupVerticalPadding)
        .padding(.bottom, 2)
    }

    // MARK: - Search

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var searchResults: [SettingsSearchIndex.Result] {
        searchSession.search(
            searchText,
            language: localization.resolvedLanguage,
            localize: { localization.string($0) },
            pageTitle: { $0.title(localization) }
        )
    }

    private var searchField: some View {
        SettingsSearchField(
            text: $searchText,
            placeholder: localization.string(.settingsSearchPlaceholder)
        )
        .frame(height: SettingsSidebarMetrics.searchFieldHeight)
        .accessibilityLabel(localization.string(.settingsSearchPlaceholder))
    }

    @ViewBuilder
    private var searchResultsList: some View {
        let results = searchResults
        let pageResults = results.filter { $0.entry == nil }
        let settingResults = results.filter { $0.entry != nil }

        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 2) {
                if results.isEmpty {
                    Text(localization.string(.settingsSearchNoResults))
                        .font(.system(size: SettingsSidebarMetrics.searchResultTitleFontSize))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 12)
                } else {
                    if results.first?.entry == nil {
                        searchResultGroup(.settingsSearchPagesHeader, results: pageResults)
                        searchResultGroup(.settingsSearchSettingsHeader, results: settingResults)
                    } else {
                        searchResultGroup(.settingsSearchSettingsHeader, results: settingResults)
                        searchResultGroup(.settingsSearchPagesHeader, results: pageResults)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SettingsSidebarMetrics.horizontalPadding)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func searchResultGroup(
        _ title: LocalizationKey,
        results: [SettingsSearchIndex.Result]
    ) -> some View {
        if !results.isEmpty {
            searchGroupHeader(localization.string(title))
            ForEach(results) { result in
                searchResultRow(result)
            }
        }
    }

    private func searchGroupHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(
                size: SettingsSidebarMetrics.searchGroupHeaderFontSize,
                weight: .semibold
            ))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 2)
    }

    @ViewBuilder
    private func searchResultRow(_ result: SettingsSearchIndex.Result) -> some View {
        let isSelected = navigation.selectedSection == result.section

        return Button {
            selectSearchResult(result)
        } label: {
            HStack(spacing: SettingsSidebarMetrics.iconTextSpacing) {
                if let entry = result.entry {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(localization.string(entry.title))
                            .font(.system(size: SettingsSidebarMetrics.searchResultTitleFontSize))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        HStack(spacing: 4) {
                            if entry.isGroup {
                                Text(localization.string(.settingsSearchGroupBadge))
                                    .font(.system(
                                        size: SettingsSidebarMetrics.searchResultBreadcrumbFontSize,
                                        weight: .semibold
                                    ))
                                    .foregroundStyle(.tertiary)
                            }
                            Text(result.section.title(localization))
                                .font(.system(
                                    size: SettingsSidebarMetrics.searchResultBreadcrumbFontSize
                                ))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let prerequisite = entry.prerequisite {
                            Text(localization.format(
                                .settingsSearchPrerequisite,
                                localization.string(prerequisite.parent),
                                localization.string(prerequisite.option)
                            ))
                            .font(.system(size: SettingsSidebarMetrics.searchResultBreadcrumbFontSize))
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                } else {
                    SettingsIcon(
                        glyph: result.section.glyph,
                        tint: result.section.tint,
                        size: SettingsSidebarMetrics.tileSize
                    )
                    Text(result.section.title(localization))
                        .font(.system(
                            size: SettingsSidebarMetrics.searchResultTitleFontSize,
                            weight: .medium
                        ))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(minHeight: SettingsSidebarMetrics.searchResultRowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(
                    cornerRadius: SettingsSidebarMetrics.pageRowCornerRadius,
                    style: .continuous
                )
                .fill(isSelected ? selectionFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .help(result.entry.map { localization.string($0.title) }
            ?? result.section.title(localization))
    }

    private func selectSearchResult(_ result: SettingsSearchIndex.Result) {
        // Deep-scroll to the setting's group/segment on its page. The page
        // reads this through the shared environment model, so the section
        // change and the scroll land in the same commit.
        searchReveal.post(result.entry?.reveal, mainIcon: result.entry?.mainIcon)
        // Keep the query and the result list visible, like System Settings:
        // selecting one result only changes the detail page, so the user can
        // step through the other matches without retyping.
        withAnimation(reduceMotion ? nil : .easeInOut(duration: SettingsSidebarMetrics.expandAnimationDuration)) {
            navigation.apply(section: result.section)
        }
    }

    /// A folder row plus its pages when expanded. Expansion is independent per
    /// folder, so several folders can be open at the same time.
    @ViewBuilder
    private func groupBlock(_ group: SettingsSidebarGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            groupRow(group)

            if navigation.isExpanded(group) {
                ForEach(group.items) { item in
                    itemRow(item)
                }
            }
        }
    }

    /// Scrolls the active page row into view without ever shifting it
    /// horizontally. The row exists because selecting a page opens its folder;
    /// the pinned group is always visible, so it never scrolls.
    private func revealSelection(_ proxy: ScrollViewProxy, animated: Bool = true) {
        let target = navigation.selectedItem
        guard
            SettingsSidebarGroup.scrollingGroups.contains(target.group),
            navigation.isExpanded(target.group)
        else { return }

        if animated {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: SettingsSidebarMetrics.expandAnimationDuration)) {
                proxy.scrollTo(target, anchor: .center)
            }
        } else {
            proxy.scrollTo(target, anchor: .center)
        }
    }

    /// A key window uses a light accent wash; a background window uses the
    /// system's unemphasized selection colour so no saturated accent lingers.
    private var selectionFill: Color {
        controlActiveState == .inactive
            ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
            : Color.accentColor.opacity(SettingsSidebarMetrics.activeSelectionOpacity)
    }

    private func groupRow(_ group: SettingsSidebarGroup) -> some View {
        let isExpanded = navigation.isExpanded(group)

        return Button {
            toggleGroup(group)
        } label: {
            HStack(alignment: .center, spacing: SettingsSidebarMetrics.iconTextSpacing) {
                SettingsIcon(
                    glyph: group.glyph,
                    tint: group.tint,
                    size: SettingsSidebarMetrics.tileSize
                )

                Text(group.title(localization))
                    .font(.system(
                        size: SettingsSidebarMetrics.categoryFontSize,
                        weight: .regular
                    ))
                    .foregroundStyle(Color.primary)
                    // Folder names ("Monitoring & Data", "Überwachung & Daten")
                    // are wider than a 196 pt sidebar can show on one line; let
                    // them wrap to two instead of truncating the domain name.
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(
                        size: SettingsSidebarMetrics.chevronPointSize,
                        weight: .semibold
                    ))
                    .foregroundStyle(.secondary)
                    // Rotate in lockstep with the expand animation rather
                    // than swapping glyphs, so the arrow never jumps.
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .padding(.horizontal, SettingsSidebarMetrics.rowHorizontalPadding)
            .frame(minHeight: SettingsSidebarMetrics.categoryRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(
            isExpanded
                ? localization.string(.commonExpanded)
                : localization.string(.commonCollapsed)
        )
        .help(group.title(localization))
        // Stable scroll target for `ScrollViewReader`.
        .id(group)
    }

    /// A fixed footer page: the old app-wide row with its coloured tile, but
    /// without a disclosure chevron because the footer cannot expand.
    private func pinnedRow(_ item: SettingsSidebarItem) -> some View {
        let section = item.section
        let isSelected = navigation.isSelected(item)
        let isAbout = item == .page(.about)

        return Button {
            select(item)
        } label: {
            HStack(alignment: .center, spacing: SettingsSidebarMetrics.iconTextSpacing) {
                SettingsIcon(
                    glyph: section.glyph,
                    tint: section.tint,
                    size: SettingsSidebarMetrics.tileSize
                )

                Text(item.title(localization))
                    .font(.system(
                        size: SettingsSidebarMetrics.categoryFontSize,
                        weight: isSelected ? .medium : .regular
                    ))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if isAbout {
                    Text("v\(AppMetadata.versionShortString)")
                        .font(.system(
                            size: SettingsSidebarMetrics.aboutVersionFontSize,
                            weight: .regular,
                            design: .rounded
                        ))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, SettingsSidebarMetrics.rowHorizontalPadding)
            .frame(height: SettingsSidebarMetrics.categoryRowHeight)
            .background(
                RoundedRectangle(
                    cornerRadius: SettingsSidebarMetrics.categoryCornerRadius,
                    style: .continuous
                )
                .fill(isSelected ? selectionFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        // The About row shows only the short version so it cannot wrap or
        // truncate; the full identity stays in the tooltip and the About pane.
        .help(
            isAbout
                ? DevelopmentBuildPresentation.aboutSidebarDetail(
                    version: AppMetadata.versionDisplayString,
                    codename: AppMetadata.developmentCodename
                )
                : item.title(localization)
        )
        // Stable scroll target for `ScrollViewReader`.
        .id(item)
    }

    private func itemRow(_ item: SettingsSidebarItem) -> some View {
        let isSelected = navigation.isSelected(item)
        let isAbout = item == .page(.about)

        return Button {
            select(item)
        } label: {
            HStack(spacing: 0) {
                Text(item.title(localization))
                    .font(.system(
                        size: SettingsSidebarMetrics.pageRowFontSize,
                        weight: isSelected ? .medium : .regular
                    ))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    // Compact rows stay one line where the locale fits; longer
                    // translations wrap to a second line instead of truncating.
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                if isAbout {
                    Text("v\(AppMetadata.versionShortString)")
                        .font(.system(
                            size: SettingsSidebarMetrics.aboutVersionFontSize,
                            weight: .regular,
                            design: .rounded
                        ))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, SettingsSidebarMetrics.pageRowHorizontalPadding)
            .frame(minHeight: SettingsSidebarMetrics.pageRowHeight)
            .background(
                RoundedRectangle(
                    cornerRadius: SettingsSidebarMetrics.pageRowCornerRadius,
                    style: .continuous
                )
                .fill(isSelected ? selectionFill : Color.clear)
            )
            // Inset the whole row (background included) so the highlight never
            // spans the full sidebar and the text nests under its folder.
            .padding(.leading, SettingsSidebarMetrics.pageRowIndent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        // The About row shows only the short version so it cannot wrap or
        // truncate; the full identity (version + development codename) stays
        // available in the tooltip and in the About pane itself.
        .help(
            isAbout
                ? DevelopmentBuildPresentation.aboutSidebarDetail(
                    version: AppMetadata.versionDisplayString,
                    codename: AppMetadata.developmentCodename
                )
                : item.title(localization)
        )
        // Stable scroll target for `ScrollViewReader`.
        .id(item)
    }

    // MARK: - Menu bar preview appearance

    /// `true` when the preview should draw the dark menu bar backdrop. It follows
    /// the live system appearance until the user taps the card's toggle, so the
    /// preview opens in the same light/dark mode as the real menu bar (#290).
    private var previewIsDark: Bool {
        Self.previewIsDark(override: previewOverrideIsDark, systemColorScheme: systemColorScheme)
    }

    /// Resolves the preview backdrop: a manual override wins, otherwise the live
    /// system appearance decides. Kept as a static so it can be tested without a
    /// live window.
    static func previewIsDark(override: Bool?, systemColorScheme: ColorScheme) -> Bool {
        override ?? (systemColorScheme == .dark)
    }

    /// Binding for the section panes: a manual toggle is remembered for this
    /// window, while an untouched preview keeps tracking the system appearance.
    private var previewIsDarkBinding: Binding<Bool> {
        Binding(
            get: { previewIsDark },
            set: { previewOverrideIsDark = $0 }
        )
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch navigation.selectedSection {
        case .appIcon:
            AppIconSectionView(
                store: store,
                statusStore: statusStore,
                inputSourceController: inputSourceController,
                previewIsDark: previewIsDarkBinding,
                onShowIconGuide: onShowIconGuide,
                peekPendingMenuBarInstanceID: peekPendingMenuBarInstanceID,
                consumePendingMenuBarInstance: consumePendingMenuBarInstance
            )
        case .dock:
            DockSectionView(
                store: store,
                statusStore: statusStore
            )
        case .battery:
            BatterySectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: previewIsDarkBinding,
                chargeToFullNow: chargeToFullNow,
                legacyChargeLimit: legacyChargeLimit
            )
        case .keepAwake:
            QuickActionsSectionView(store: store)
        case .network:
            NetworkSectionView(
                store: store,
                statusStore: statusStore,
                inputSourceController: inputSourceController,
                previewIsDark: previewIsDarkBinding
            )
        case .bluetooth:
            BluetoothSectionView(
                store: store,
                statusStore: statusStore,
                bluetoothDevices: statusStore.bluetoothDevices,
                appleDeviceDiscovery: statusStore.appleDeviceDiscovery,
                previewIsDark: previewIsDarkBinding
            )
        case .audio:
            AudioSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: previewIsDarkBinding
            )
        case .brightness:
            BrightnessSectionView(store: store, statusStore: statusStore)
        case .monitor:
            HardwareMonitorSectionView(store: store)
        case .collection:
            CollectionSettingsSectionView(
                store: store,
                statusStore: statusStore,
                hardware: statusStore.hardwareMetrics
            )
        case .colors:
            ColorsSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: previewIsDarkBinding
            )
        case .popover:
            PopoverSectionView(store: store, statusStore: statusStore)
        case .general:
            GeneralSectionView(
                store: store,
                localization: localization,
                globalShortcutController: globalShortcutController,
                statusStore: statusStore,
                chargeToFullNow: chargeToFullNow,
                legacyChargeLimit: legacyChargeLimit,
                transferSession: transferSession,
                onResetWindowSize: onResetWindowSize
            )
        case .menuBarInstances:
            MenuBarInstancesSectionView(
                store: store,
                statusStore: statusStore,
                localization: localization,
                previewIsDark: previewIsDarkBinding,
                peekPendingMenuBarInstanceID: peekPendingMenuBarInstanceID,
                consumePendingMenuBarInstance: consumePendingMenuBarInstance
            )
        case .menuBarGroups:
            MenuBarGroupsSectionView(
                store: store,
                statusStore: statusStore,
                localization: localization
            )
        case .about:
            AboutSectionView()
        }
    }

    static let sidebarWidth: CGFloat = 196
    /// Default content size the first time the window opens. Once the user has
    /// resized or moved it, the window restores its saved frame instead (#304).
    static let width: CGFloat = 1000
    /// Tall enough for the full sidebar to be visible without scrolling on a
    /// normal display. Short screens clamp to their visible area.
    static let height: CGFloat = 650

    /// First-open content size. The saved frame still wins on later launches.
    static func defaultContentSize(for visibleFrame: NSRect?) -> NSSize {
        guard let visibleFrame else { return NSSize(width: width, height: height) }
        let availableHeight = max(minimumHeight, visibleFrame.height - 80)
        return NSSize(width: max(minimumWidth, width), height: min(height, availableHeight))
    }
    /// Minimum content size the window is raised to whenever it opens: a saved
    /// frame smaller than this is grown to it.
    ///
    /// Width leaves the detail column at its comfortable two-column editor
    /// size. The menu-bar instance list is never hidden at narrower widths: it
    /// gives up width first and the editor keeps its usable minimum. Height
    /// keeps the tallest settings page usable; pages still scroll vertically on
    /// shorter screens. Growing past this (zoom, full screen, manual resizing)
    /// stays free (#304). A live drag may shrink below this to
    /// `dragMinimumWidth`; the next open raises it back.
    static let minimumWidth: CGFloat = 1000
    /// Smallest width the user can drag the window down to during a live
    /// resize. Opening the window still raises anything below `minimumWidth`
    /// back to 1000; this lower floor only applies while dragging.
    static let dragMinimumWidth: CGFloat = 900
    static let minimumHeight: CGFloat = 650
}
