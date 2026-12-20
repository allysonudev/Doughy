//
//  RecipeListView.swift
//  Doughy

import SwiftUI

struct RecipeListView: View {
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(RecipeStore.self) var store
    @Environment(CollectionAppearanceStore.self) var appearanceStore
    @State var showingCreate = false
    @State var editingRecipe: RecipeWrapper?
    @State var editingActiveRecipe = false
    @State var copyingRecipe: RecipeWrapper?
    @State var sharingRecipe: RecipeWrapper?
    @State var historyRecipe: RecipeWrapper?
    @State var showingSettings = false
    @State var pendingShareAuthor: String = ""
    @State var deletionError: String?
    @State var intentScanImage: UIImage? = nil
    @State var initialWebsiteImportURL: URL? = nil
    @State var createDefaultCollectionName: String?
    @State var openScanOptionsOnCreate = false
    @State var path: [RecipeWrapper] = []
    @State var collapsedCollections: Set<String> = {
        Set(UserDefaults.standard.array(forKey: "collapsedCollections") as? [String] ?? [])
    }()
    @State var showingNewUserOnboarding = false
    @State var showingWhatsNew = false
    @State var selectedRecipe: RecipeWrapper?
    @State var bakeSession = RecipeBakeSession()
    @State var showingTabletLibrary = false
    @State private var pendingTabletLibraryCollectionReveal: TabletCollectionReveal?
    @State var tabletCollectionVisibleSections: [String: TabletCollectionVisibleSection] = [:]
    @State var appliedRecipeSearchText = ""
    @State var isRecipeSearchFocused = false

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                tabletContent
            } else {
                phoneContent
            }
        }
        .fullScreenCover(isPresented: $showingCreate, onDismiss: {
            store.refresh()
            intentScanImage = nil
            initialWebsiteImportURL = nil
            createDefaultCollectionName = nil
            openScanOptionsOnCreate = false
        }) {
            CreateRecipeView(initialScanImage: intentScanImage,
                             openScanOptionsOnAppear: openScanOptionsOnCreate,
                             initialWebsiteImportURL: initialWebsiteImportURL,
                             defaultCollectionName: createDefaultCollectionName,
                             onSave: openSavedRecipe)
                .environment(store)
                .environment(appearanceStore)
        }
        .fullScreenCover(item: $editingRecipe, onDismiss: {
            editingActiveRecipe = false
            store.refresh()
        }) { wrapper in
            CreateRecipeView(editingRecipe: wrapper.recipe, onSave: finishEditingRecipe)
                .environment(store)
                .environment(appearanceStore)
        }
        .fullScreenCover(item: $copyingRecipe, onDismiss: { store.refresh() }) { wrapper in
            CreateRecipeView(copyingRecipe: wrapper.recipe, onSave: openSavedRecipe)
                .environment(store)
                .environment(appearanceStore)
        }
        .sheet(item: $sharingRecipe, onDismiss: { pendingShareAuthor = "" }) { wrapper in
            RecipeShareView(recipe: wrapper.recipe, initialAuthorName: pendingShareAuthor)
                .environment(appearanceStore)
        }
        .sheet(item: $historyRecipe, onDismiss: { store.refresh() }) { wrapper in
            NavigationStack {
                RecipeHistoryView(recipe: wrapper.recipe)
            }
            .environment(store)
        }
        .fullScreenCover(isPresented: $showingSettings) {
            SettingsView(showsCloseButton: true)
                .environment(store)
                .environment(appearanceStore)
        }
        .sheet(item: Binding(get: { store.pendingImport }, set: { store.pendingImport = $0 })) { payload in
            ImportRecipeView(payload: payload)
                .environment(store)
                .environment(appearanceStore)
        }
        .alert("Error", isPresented: Binding(
            get: { deletionError != nil },
            set: { if !$0 { deletionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deletionError ?? "")
        }
        .onAppear {
            checkOnboarding()
            openPendingWebsiteImportIfNeeded()
            openPendingScanShortcutIfNeeded()
            restoreTabletSelectionIfNeeded()
        }
        .onChange(of: horizontalSizeClass) { _, sizeClass in
            if sizeClass == .regular {
                restoreTabletSelectionIfNeeded()
            } else {
                showingTabletLibrary = false
                pendingTabletLibraryCollectionReveal = nil
                isRecipeSearchFocused = false
            }
        }
        .onChange(of: store.collections.map(\.name)) { _, names in
            restoreTabletSelectionIfNeeded()
            appearanceStore.cleanupOrphans(validNames: Set(names))
        }
        .onChange(of: store.pendingIntentImage) { _, image in
            guard let image else { return }
            intentScanImage = image
            openScanOptionsOnCreate = false
            store.pendingIntentImage = nil
            createDefaultCollectionName = defaultCollectionForCreateSheet()
            showingCreate = true
        }
        .onChange(of: store.pendingScanShortcut) { _, pending in
            guard pending else { return }
            openPendingScanShortcutIfNeeded()
        }
        .onChange(of: store.pendingWebsiteImport) { _, pending in
            guard pending != nil else { return }
            openPendingWebsiteImportIfNeeded()
        }
        .onChange(of: store.pendingShareIntent) { (_: PendingShareRequest?, pending: PendingShareRequest?) in
            guard let pending else { return }
            store.pendingShareIntent = nil
            guard let col = store.collections.first(where: { $0.name == pending.collection }),
                  let recipe = col.recipes.first(where: { $0.name == pending.recipeName }) else { return }
            pendingShareAuthor = pending.recipientName ?? ""
            sharingRecipe = RecipeWrapper(recipe: recipe)
        }
        .onChange(of: store.pendingOpenIntent) { (_: PendingOpenRecipeRequest?, pending: PendingOpenRecipeRequest?) in
            guard let pending else { return }
            store.pendingOpenIntent = nil
            openRecipe(named: pending.recipeName, collection: pending.collection)
        }
        .fullScreenCover(isPresented: $showingNewUserOnboarding) {
            OnboardingView()
        }
        .sheet(isPresented: $showingWhatsNew) {
            WhatsNewView()
        }
    }

    var phoneContent: some View {
        NavigationStack(path: Binding(get: { path }, set: updateCompactPath)) {
            mainContent
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showingSettings = true } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Settings")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { presentCreateRecipe() } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityIdentifier("addRecipeButton")
                        .accessibilityLabel("Add recipe")
                    }
                }
                .recipeListSearch(
                    appliedSearchText: $appliedRecipeSearchText
                )
                .navigationDestination(for: RecipeWrapper.self) { wrapper in
                    CalculatorView(
                        recipe: wrapper.recipe,
                        session: bakeSession,
                        onEdit: editActiveRecipe,
                        onCopy: { copyingRecipe = RecipeWrapper(recipe: $0) },
                        onShare: { sharingRecipe = RecipeWrapper(recipe: $0) }
                    )
                    .id(wrapper.id)
                }
        }
    }

    var tabletContent: some View {
        GeometryReader { proxy in
            let libraryWidth = min(320, max(0, proxy.size.width - 78))
            let fitsInlineLibrary = proxy.size.width >= 980
            HStack(spacing: 0) {
                tabletRail
                    .zIndex(2)
                if showingTabletLibrary && fitsInlineLibrary {
                    tabletLibraryPane(width: libraryWidth)
                }
                PaneDivider()
                GeometryReader { sessionArea in
                    ZStack(alignment: .leading) {
                        if let wrapper = selectedRecipe {
                            tabletSession(for: wrapper)
                                .accessibilityHidden(showingTabletLibrary && !fitsInlineLibrary)
                                .ignoresKeyboardSafeArea(isRecipeSearchFocused)
                        } else {
                            ContentUnavailableView(
                                "No Recipes",
                                systemImage: "fork.knife",
                                description: Text("Tap + to create your first recipe.")
                            )
                        }

                        if showingTabletLibrary && !fitsInlineLibrary {
                            Button {
                                hideTabletLibrary()
                            } label: {
                                Color.black.opacity(0.24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Close recipes")
                            .transition(.opacity)
                            tabletLibraryPane(width: libraryWidth)
                                .zIndex(1)
                        }
                    }
                    .frame(width: sessionArea.size.width, height: sessionArea.size.height)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Explicit: iPadOS 26 doesn't reliably auto-extend `.background(_:)` colors
        // into the safe areas, which left a hairline of window background on screen edges.
        .background { Color(.systemGroupedBackground).ignoresSafeArea() }
    }

    func tabletLibraryPane(width: CGFloat) -> some View {
        tabletRecipeList
            .frame(width: width)
            .transition(.move(edge: .leading))
    }

    func tabletSession(for wrapper: RecipeWrapper) -> some View {
        let current = RecipeWrapper(recipe: bakeSession.currentRecipe(in: store, fallback: wrapper.recipe))
        return TabletBakeSessionView(
            recipe: wrapper.recipe,
            session: bakeSession,
            onEdit: { editActiveRecipe(current.recipe) },
            onCopy: { copyingRecipe = current },
            onShare: { sharingRecipe = current },
            onHistory: { historyRecipe = current }
        )
        .id(wrapper.id)
    }

    func checkOnboarding() {
        let args = ProcessInfo.processInfo.arguments

        // Checked before the general "-UITesting" bypass below so UI tests can opt into
        // exercising the onboarding/what's-new screens explicitly, while every other
        // -UITesting launch keeps skipping onboarding entirely (fresh in-memory store,
        // no unrelated fullScreenCover/sheet in the way of other UI tests).
        if args.contains("-ForceNewUserOnboarding") {
            showingNewUserOnboarding = true
            return
        }
        if args.contains("-ForceWhatsNew") {
            showingWhatsNew = true
            return
        }

        guard !args.contains("-UITesting") else { return }

        guard let current = UIApplication.appVersion else { return }
        // Hydrated from iCloud at Settings.shared init when local storage is missing (e.g.
        // after an uninstall/reinstall), so a returning user on the same iCloud account
        // isn't shown the full onboarding flow again.
        let seen = UserDefaults.standard.string(forKey: Settings.lastOnboardingVersionKey)

        defer { Settings.shared.setLastOnboardingVersion(current) }

        if seen == nil {
            if store.isNewInstall {
                showingNewUserOnboarding = true
            } else {
                showingWhatsNew = true
            }
        } else if seen != current {
            showingWhatsNew = true
        }
    }

    func openPendingScanShortcutIfNeeded() {
        guard store.pendingScanShortcut else { return }
        store.pendingScanShortcut = false
        intentScanImage = nil
        initialWebsiteImportURL = nil
        openScanOptionsOnCreate = true
        createDefaultCollectionName = defaultCollectionForCreateSheet()
        showingCreate = true
    }

    func openPendingWebsiteImportIfNeeded() {
        guard let pending = store.pendingWebsiteImport else { return }
        store.pendingWebsiteImport = nil
        intentScanImage = nil
        openScanOptionsOnCreate = false
        initialWebsiteImportURL = pending.url
        createDefaultCollectionName = defaultCollectionForCreateSheet()
        showingCreate = true
    }

    func restoreTabletSelectionIfNeeded() {
        guard horizontalSizeClass == .regular, selectedRecipe == nil else { return }
        guard let wrapper = savedLastActiveRecipe().map(RecipeWrapper.init) ?? firstRecipeWrapper else { return }
        setSelectedRecipe(wrapper, restoreBatchSettings: true)
        path = [wrapper]
    }

    func select(recipe: any RecipeProtocol) {
        let wrapper = RecipeWrapper(recipe: recipe)
        setSelectedRecipe(wrapper, restoreBatchSettings: horizontalSizeClass == .regular)
        path = [wrapper]
        saveLastActive(recipe: recipe)
    }

    func updateCompactPath(_ newPath: [RecipeWrapper]) {
        if let wrapper = newPath.last, wrapper != path.last {
            setSelectedRecipe(wrapper, restoreBatchSettings: false)
        } else if newPath.isEmpty, !path.isEmpty {
            selectedRecipe = nil
        }
        path = newPath
    }

    func setSelectedRecipe(_ wrapper: RecipeWrapper, restoreBatchSettings: Bool) {
        guard selectedRecipe != wrapper else { return }
        let session = RecipeBakeSession()
        if restoreBatchSettings {
            let defaults = UserDefaults.standard
            let quantity = defaults.integer(forKey: TabletBakeSessionKeys.quantity(for: wrapper.recipe))
            let size = defaults.double(forKey: TabletBakeSessionKeys.singleBatchSize(for: wrapper.recipe))
            session.doughCount = quantity > 0 ? quantity : nil
            session.singleDoughWeight = size > 0 ? size : nil
        }
        selectedRecipe = wrapper
        bakeSession = session
    }

    func openSavedRecipe(_ recipe: any RecipeProtocol) {
        openRecipe(named: recipe.name, collection: recipe.collection)
    }

    func editActiveRecipe(_ recipe: any RecipeProtocol) {
        editingActiveRecipe = true
        editingRecipe = RecipeWrapper(recipe: recipe)
    }

    func finishEditingRecipe(_ recipe: any RecipeProtocol) {
        guard editingActiveRecipe else {
            openSavedRecipe(recipe)
            return
        }
        bakeSession.resetIngredientAdjustmentsAfterEdit()
        let wrapper = RecipeWrapper(recipe: recipe)
        selectedRecipe = wrapper
        path = [wrapper]
        saveLastActive(recipe: recipe)
    }

    func openRecipe(named name: String, collection: String) {
        store.refresh()
        guard let recipe = store.collections
            .first(where: { $0.name == collection })?
            .recipes.first(where: { $0.name == name }) else { return }
        select(recipe: recipe)
        hideTabletLibrary()
    }

    var firstRecipeWrapper: RecipeWrapper? {
        store.collections.first?.recipes.first.map { RecipeWrapper(recipe: $0) }
    }

    func savedLastActiveRecipe() -> (any RecipeProtocol)? {
        guard let collection = UserDefaults.standard.string(forKey: TabletBakeSessionKeys.lastCollection),
              let name = UserDefaults.standard.string(forKey: TabletBakeSessionKeys.lastRecipe) else { return nil }
        return store.collections
            .first { $0.name == collection }?
            .recipes.first { $0.name == name }
    }

    func saveLastActive(recipe: any RecipeProtocol) {
        UserDefaults.standard.set(recipe.collection, forKey: TabletBakeSessionKeys.lastCollection)
        UserDefaults.standard.set(recipe.name, forKey: TabletBakeSessionKeys.lastRecipe)
    }

    var activeTabletCollectionName: String? {
        (selectedRecipe ?? firstRecipeWrapper)?.recipe.collection
    }

    func defaultCollectionForCreateSheet() -> String? {
        if horizontalSizeClass == .regular {
            return activeTabletCollectionName ?? store.defaultCollectionForNewRecipe
        }
        return store.defaultCollectionForNewRecipe
    }

    func presentCreateRecipe() {
        intentScanImage = nil
        initialWebsiteImportURL = nil
        openScanOptionsOnCreate = false
        createDefaultCollectionName = defaultCollectionForCreateSheet()
        showingCreate = true
    }

    func showTabletLibrary(for collectionName: String) {
        if showingTabletLibrary,
           let recipe = filteredRecipeSections.first(where: { $0.id == collectionName })?.recipes.first {
            select(recipe: recipe)
        }
        pendingTabletLibraryCollectionReveal = TabletCollectionReveal(
            collectionName: collectionName,
            scrollIfVisible: showingTabletLibrary
        )
        withAnimation(.snappy) {
            showingTabletLibrary = true
        }
    }

    func hideTabletLibrary() {
        pendingTabletLibraryCollectionReveal = nil
        withAnimation(.snappy) {
            showingTabletLibrary = false
        }
    }

    /// Describes a collection's resolved icon/color for UI testing, since `CollectionAvatar`
    /// itself renders as an accessibility-hidden decorative image.
    func collectionAvatarDescription(for collectionName: String) -> String {
        let appearance = appearanceStore.appearance(for: collectionName)
        return "icon:\(appearance.iconKey ?? "none"), color:\(appearance.colorKey ?? "none")"
    }

    var mainContent: some View {
        Group {
            if store.collections.isEmpty {
                ContentUnavailableView(
                    "No Recipes",
                    systemImage: "fork.knife",
                    description: Text("Tap + to create your first recipe.")
                )
            } else if isFilteringRecipes && filteredRecipeSections.isEmpty {
                ContentUnavailableView(
                    "No Results",
                    systemImage: "magnifyingglass",
                    description: Text("No recipes match \"\(trimmedRecipeSearchText)\".")
                )
            } else {
                recipeList(filteredRecipeSections)
            }
        }
    }

    var trimmedRecipeSearchText: String {
        appliedRecipeSearchText
    }

    var isFilteringRecipes: Bool {
        !trimmedRecipeSearchText.isEmpty
    }

    var filteredRecipeSections: [RecipeListSection] {
        let searchText = trimmedRecipeSearchText
        return store.collections.compactMap { collection -> RecipeListSection? in
            let recipes: [any RecipeProtocol]
            if !searchText.isEmpty {
                recipes = collection.recipes.filter { recipe in
                    recipe.name.localizedCaseInsensitiveContains(searchText)
                }
            } else {
                recipes = collection.recipes
            }

            guard !recipes.isEmpty else { return nil }
            return RecipeListSection(collection: collection, recipes: recipes)
        }
    }

    func recipeList(_ sections: [RecipeListSection]) -> some View {
        List {
            ForEach(sections) { section in
                let collection = section.collection
                let isCollapsed = collapsedCollections.contains(collection.name)
                Section {
                    if !isCollapsed || isFilteringRecipes {
                        ForEach(section.recipes, id: \.name) { recipe in
                            NavigationLink(value: RecipeWrapper(recipe: recipe)) {
                                Text(recipe.name)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) {
                                    do {
                                        try store.delete(recipe: recipe)
                                    } catch {
                                        deletionError = String(
                                            format: String(localized: "recipe_list.delete_failed", defaultValue: "Could not delete \"%@\"."),
                                            recipe.name
                                        )
                                    }
                                }
                                Button("Edit") {
                                    editingRecipe = RecipeWrapper(recipe: recipe)
                                }
                                .tint(.blue)
                            }
                            .swipeActions(edge: .leading) {
                                Button("Share") {
                                    sharingRecipe = RecipeWrapper(recipe: recipe)
                                }
                                .tint(.green)
                            }
                            .contextMenu {
                                Button {
                                    sharingRecipe = RecipeWrapper(recipe: recipe)
                                } label: {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }
                                Button {
                                    copyingRecipe = RecipeWrapper(recipe: recipe)
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                                Button {
                                    editingRecipe = RecipeWrapper(recipe: recipe)
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    do {
                                        try store.delete(recipe: recipe)
                                    } catch {
                                        deletionError = String(
                                            format: String(localized: "recipe_list.delete_failed", defaultValue: "Could not delete \"%@\"."),
                                            recipe.name
                                        )
                                    }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                        .onMove { offsets, target in
                            store.moveRecipes(in: collection.name, fromOffsets: offsets, toOffset: target)
                        }
                        .moveDisabled(isFilteringRecipes)
                    }
                } header: {
                    Button {
                        withAnimation {
                            if isCollapsed {
                                collapsedCollections.remove(collection.name)
                            } else {
                                collapsedCollections.insert(collection.name)
                            }
                            UserDefaults.standard.set(Array(collapsedCollections), forKey: "collapsedCollections")
                        }
                    } label: {
                        HStack(spacing: 8) {
                            CollectionAvatar(collection: collection.name, size: 22)
                            Text(DefaultLocalization.collectionName(collection.name))
                            Spacer()
                            Image(systemName: "chevron.down")
                                .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(isCollapsed ? "Expand" : "Collapse")
                    // `CollectionAvatar` itself is accessibility-hidden (decorative), so its resolved
                    // icon/color is exposed here as an accessibility *value* on the header button
                    // instead - this is additive and doesn't disturb the button's identifier/label
                    // (still the collection name, per HomeScreenUITests's `app.buttons["Bagels"]`
                    // lookups) that other tests rely on.
                    .accessibilityValue(collectionAvatarDescription(for: collection.name))
                }
            }
            searchOverlayListSpacer
        }
    }

    var searchOverlayListSpacer: some View {
        Color.clear
            .frame(height: recipeSearchOverlayReservedHeight)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
    }

    var recipeSearchOverlayReservedHeight: CGFloat {
        72
    }

    var tabletRailCollectionIconSize: CGFloat {
        54
    }

    var tabletRail: some View {
        VStack(spacing: 18) {
            Button {
                presentCreateRecipe()
            } label: {
                Image(systemName: "plus")
                    .font(.title3)
                    .frame(width: 46, height: 46)
            }
            .buttonStyle(.bordered)
            .tabletIconButtonChrome()
            .accessibilityIdentifier("addRecipeButton")
            .accessibilityLabel("Add recipe")

            if !store.collections.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 12) {
                        ForEach(store.collections, id: \.name) { collection in
                            tabletCollectionButton(for: collection)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .frame(maxHeight: .infinity)
            } else {
                Spacer()
            }

            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.title3)
                    .frame(width: 46, height: 46)
            }
            .buttonStyle(.bordered)
            .tabletIconButtonChrome()
            .accessibilityLabel("Settings")
        }
        .padding(.vertical, 18)
        .frame(width: 78)
        // The rail is beside the home indicator. Align its actions to the visible rail edges.
        .ignoresSafeArea(.container, edges: .bottom)
        .paneBackground {
            Color.clear
                .railGlassSurface()
        }
    }

    func tabletCollectionButton(for collection: RecipeCollection) -> some View {
        let isActive = activeTabletCollectionName == collection.name
        let closesLibrary = showingTabletLibrary && isActive
        let label = DefaultLocalization.collectionName(collection.name)

        return Button {
            if closesLibrary {
                hideTabletLibrary()
            } else {
                showTabletLibrary(for: collection.name)
            }
        } label: {
            CollectionAvatar(collection: collection.name, size: tabletRailCollectionIconSize)
                .frame(width: tabletRailCollectionIconSize, height: tabletRailCollectionIconSize)
                .overlay {
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .opacity(isActive ? 1 : 0)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(closesLibrary ? Text("Close recipes") : Text("Show \(label) recipes"))
    }

    var tabletRecipeList: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                List {
                    if isFilteringRecipes && filteredRecipeSections.isEmpty {
                        ContentUnavailableView(
                            "No Results",
                            systemImage: "magnifyingglass",
                            description: Text("No recipes match \"\(trimmedRecipeSearchText)\".")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(filteredRecipeSections) { section in
                            let collection = section.collection
                            Section {
                                ForEach(section.recipes, id: \.name) { recipe in
                                    let isSelected = isSelected(recipe)
                                    Button {
                                        select(recipe: recipe)
                                        hideTabletLibrary()
                                    } label: {
                                        tabletRecipeRow(recipe, isSelected: isSelected)
                                    }
                                    .background {
                                        GeometryReader { rowGeometry in
                                            Color.clear.preference(
                                                key: TabletCollectionVisibleSectionPreferenceKey.self,
                                                value: [
                                                    collection.name: .init(
                                                        header: nil,
                                                        rows: [
                                                            recipe.name: rowGeometry.frame(
                                                                in: .named(TabletRecipeListCoordinateSpace.name)
                                                            ),
                                                        ],
                                                        expectedRowCount: section.recipes.count
                                                    ),
                                                ]
                                            )
                                        }
                                    }
                                    .selectedRecipeListRow(isSelected)
                                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                                    .swipeActions(edge: .trailing) {
                                        Button("Delete", role: .destructive) {
                                            do {
                                                try store.delete(recipe: recipe)
                                            } catch {
                                                deletionError = String(
                                                    format: String(localized: "recipe_list.delete_failed", defaultValue: "Could not delete \"%@\"."),
                                                    recipe.name
                                                )
                                            }
                                        }
                                    }
                                    .contextMenu {
                                        Button {
                                            sharingRecipe = RecipeWrapper(recipe: recipe)
                                        } label: {
                                            Label("Share", systemImage: "square.and.arrow.up")
                                        }
                                        Button {
                                            copyingRecipe = RecipeWrapper(recipe: recipe)
                                        } label: {
                                            Label("Copy", systemImage: "doc.on.doc")
                                        }
                                        Button {
                                            editingRecipe = RecipeWrapper(recipe: recipe)
                                        } label: {
                                            Label("Edit", systemImage: "pencil")
                                        }
                                    }
                                }
                                .onMove { offsets, target in
                                    store.moveRecipes(in: collection.name, fromOffsets: offsets, toOffset: target)
                                }
                                .moveDisabled(isFilteringRecipes)
                            } header: {
                                HStack(spacing: 8) {
                                    CollectionAvatar(collection: collection.name, size: 22)
                                    Text(DefaultLocalization.collectionName(collection.name))
                                }
                                .id(collection.name)
                                .background {
                                    GeometryReader { headerGeometry in
                                        Color.clear.preference(
                                            key: TabletCollectionVisibleSectionPreferenceKey.self,
                                            value: [
                                                collection.name: .init(
                                                    header: headerGeometry.frame(
                                                        in: .named(TabletRecipeListCoordinateSpace.name)
                                                    ),
                                                    rows: [:],
                                                    expectedRowCount: section.recipes.count
                                                ),
                                            ]
                                        )
                                    }
                                }
                            }
                        }
                    }
                    searchOverlayListSpacer
                }
                .listStyle(.sidebar)
                .contentMargins(.top, 10, for: .scrollContent)
                .contentMargins(.horizontal, 12, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .coordinateSpace(name: TabletRecipeListCoordinateSpace.name)
                .paneBackground {
                    Color.clear
                        .tabletSidebarGlassSurface()
                }
                .statusBarCover(height: geometry.safeAreaInsets.top)
                .onPreferenceChange(TabletCollectionVisibleSectionPreferenceKey.self) { sections in
                    tabletCollectionVisibleSections = sections
                    revealPendingTabletLibraryCollectionIfNeeded(
                        using: proxy,
                        in: geometry,
                        visibleSections: sections
                    )
                }
                .onChange(of: pendingTabletLibraryCollectionReveal) {
                    revealPendingTabletLibraryCollectionIfNeeded(
                        using: proxy,
                        in: geometry,
                        visibleSections: tabletCollectionVisibleSections
                    )
                }
            }
        }
        .tabletRecipeListSearch(
            appliedSearchText: $appliedRecipeSearchText,
            isSearchFocused: $isRecipeSearchFocused
        )
    }

    func isSelected(_ recipe: any RecipeProtocol) -> Bool {
        selectedRecipe?.recipe.name == recipe.name &&
        selectedRecipe?.recipe.collection == recipe.collection
    }

    func revealPendingTabletLibraryCollectionIfNeeded(
        using proxy: ScrollViewProxy,
        in geometry: GeometryProxy,
        visibleSections: [String: TabletCollectionVisibleSection]
    ) {
        guard let reveal = pendingTabletLibraryCollectionReveal else { return }
        pendingTabletLibraryCollectionReveal = nil
        let collectionName = reveal.collectionName
        guard filteredRecipeSections.contains(where: { $0.id == collectionName }),
              reveal.scrollIfVisible || !isTabletCollectionFullyVisible(
                  collectionName,
                  in: geometry,
                  visibleSections: visibleSections
              ) else {
            return
        }

        withAnimation(.snappy) {
            proxy.scrollTo(collectionName, anchor: UnitPoint(x: 0.5, y: 0.12))
        }
    }

    func isTabletCollectionFullyVisible(
        _ collectionName: String,
        in geometry: GeometryProxy,
        visibleSections: [String: TabletCollectionVisibleSection]
    ) -> Bool {
        guard let section = visibleSections[collectionName],
              section.isComplete,
              let frame = section.frame else { return false }
        let topVisibleY = geometry.safeAreaInsets.top
        let bottomVisibleY = geometry.size.height - recipeSearchOverlayReservedHeight
        return frame.minY >= topVisibleY - 0.5 && frame.maxY <= bottomVisibleY + 0.5
    }

    func tabletRecipeRow(_ recipe: any RecipeProtocol, isSelected: Bool) -> some View {
        HStack {
            Text(recipe.name)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
            Spacer()
        }
    }
}

extension View {
    /// The vertical navigation rail surface. Uses iOS 26 Liquid Glass when available so the
    /// recipe list refracts through the rail as it slides underneath, falling back to the
    /// `.bar` material on iOS 18–25.
    @ViewBuilder
    func railGlassSurface() -> some View {
        self.liquidGlassSurface(
            in: Rectangle(),
            tint: Color(.systemBackground).opacity(0.24)
        )
    }

    @ViewBuilder
    func tabletIconButtonChrome() -> some View {
        if #available(iOS 26.0, *) {
            self
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
        } else {
            self.buttonBorderShape(.circle)
        }
    }

    @ViewBuilder
    func tabletProminentButtonChrome() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self
        }
    }

    @ViewBuilder
    func tabletCircularGlassSurface() -> some View {
        self.liquidGlassSurface(
            in: Circle(),
            tint: Color(.systemBackground).opacity(0.18),
            interactive: true
        )
    }

    @ViewBuilder
    func tabletSidebarGlassSurface() -> some View {
        self.liquidGlassSurface(
            in: Rectangle(),
            tint: Color(.systemBackground).opacity(0.18)
        )
    }

    func recipeListSearch(appliedSearchText: Binding<String>) -> some View {
        modifier(RecipeListSearchModifier(
            appliedSearchText: appliedSearchText,
            isSearchFocused: .constant(false)
        ))
    }

    func tabletRecipeListSearch(
        appliedSearchText: Binding<String>,
        isSearchFocused: Binding<Bool>
    ) -> some View {
        modifier(RecipeListSearchModifier(
            appliedSearchText: appliedSearchText,
            isSearchFocused: isSearchFocused
        ))
    }

    @ViewBuilder
    func ignoresKeyboardSafeArea(_ isIgnored: Bool) -> some View {
        if isIgnored {
            ignoresSafeArea(.keyboard, edges: .bottom)
        } else {
            self
        }
    }

    func statusBarCover(height: CGFloat) -> some View {
        overlay(alignment: .top) {
            Color(.systemGroupedBackground)
                .frame(height: height)
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    func selectedRecipeListRow(_ isSelected: Bool) -> some View {
        if isSelected {
            listRowBackground(Color.accentColor)
        } else {
            self
        }
    }
}


// Wraps any RecipeProtocol so it can be used with NavigationLink(value:) and sheet(item:).
struct RecipeWrapper: Identifiable, Hashable {
    let id: ObjectIdentifier
    let recipe: any RecipeProtocol

    init(recipe: any RecipeProtocol) {
        self.recipe = recipe
        self.id = ObjectIdentifier(recipe as AnyObject)
    }

    static func == (lhs: RecipeWrapper, rhs: RecipeWrapper) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct RecipeListSection: Identifiable {
    let collection: RecipeCollection
    let recipes: [any RecipeProtocol]

    var id: String { collection.name }
}

private enum TabletRecipeListCoordinateSpace {
    static let name = "tabletRecipeList"
}

private struct TabletCollectionReveal: Equatable {
    let collectionName: String
    let scrollIfVisible: Bool
}

struct TabletCollectionVisibleSection: Equatable {
    var header: CGRect?
    var rows: [String: CGRect]
    var expectedRowCount: Int

    var isComplete: Bool {
        header != nil && rows.count == expectedRowCount
    }

    var frame: CGRect? {
        ([header].compactMap(\.self) + rows.values).reduce(nil) { result, frame in
            result?.union(frame) ?? frame
        }
    }

    func merged(with section: TabletCollectionVisibleSection) -> TabletCollectionVisibleSection {
        var mergedRows = rows
        mergedRows.merge(section.rows, uniquingKeysWith: { _, new in new })
        return TabletCollectionVisibleSection(
            header: section.header ?? header,
            rows: mergedRows,
            expectedRowCount: max(expectedRowCount, section.expectedRowCount)
        )
    }
}

struct TabletCollectionVisibleSectionPreferenceKey: PreferenceKey {
    static var defaultValue: [String: TabletCollectionVisibleSection] = [:]

    static func reduce(
        value: inout [String: TabletCollectionVisibleSection],
        nextValue: () -> [String: TabletCollectionVisibleSection]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { current, new in
            current.merged(with: new)
        })
    }
}

private struct RecipeListSearchModifier: ViewModifier {
    @Binding var appliedSearchText: String
    @Binding var isSearchFocused: Bool
    @FocusState private var searchFieldFocused: Bool
    @State private var searchText: String

    init(appliedSearchText: Binding<String>, isSearchFocused: Binding<Bool>) {
        _appliedSearchText = appliedSearchText
        _isSearchFocused = isSearchFocused
        _searchText = State(initialValue: appliedSearchText.wrappedValue)
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                bottomSearchBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            .task(id: searchText) {
                await applySearchTextAfterTypingPause(searchText)
            }
            .onChange(of: searchFieldFocused) { _, isFocused in
                isSearchFocused = isFocused
            }
            .onDisappear {
                isSearchFocused = false
            }
    }

    private var bottomSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Search recipes", text: $searchText)
                .focused($searchFieldFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("recipeSearchField")

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background {
            Color.clear.liquidGlassSurface(
                in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                tint: Color(.systemBackground).opacity(0.18),
                interactive: true
            )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.16), radius: 18, y: 8)
    }

    @MainActor
    private func applySearchTextAfterTypingPause(_ rawSearchText: String) async {
        let trimmedSearchText = rawSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSearchText.isEmpty {
            appliedSearchText = ""
            return
        }

        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return }
        appliedSearchText = trimmedSearchText
    }
}
