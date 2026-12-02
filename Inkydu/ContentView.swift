import SwiftUI
import InkyduEngine

struct ContentView: View {
    @StateObject private var viewModel = StoryExperienceViewModel(
        liveConversationProvider: ElevenLabsConversationProvider(),
        audioHardware: LiveKitAudioHardwareController()
    )
    @State private var isDebugOverlayVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                switch viewModel.appStage {
                case .launch:
                    LaunchScreen(onGuideTap: { viewModel.tapGuide(.launch) }) {
                        viewModel.openLibrary()
                    }
                    .onAppear {
                        OrientationLock.set(.portrait)
                    }

                case .library:
                    LibraryScreen(
                        isGuideMouthOpen: viewModel.isNarrationMouthOpen,
                        onGuideTap: { viewModel.tapGuide(.library) },
                        onConnectionGuideTap: { viewModel.tapGuide(.connection) },
                        onStopGuide: { viewModel.stopGuide() },
                        onBookTap: { viewModel.startBook(named: $0.storyFileName) }
                    )
                    .onAppear {
                        OrientationLock.set(.portrait)
                    }

                case .story:
                    if let page = viewModel.currentPage {
                        StoryScreen(
                            page: page,
                            isNarrationActive: viewModel.isNarrationActive,
                            isNarrationPaused: viewModel.isNarrationPaused,
                            isNarrationMouthOpen: viewModel.isNarrationMouthOpen || viewModel.isAgentMouthOpen,
                            childFacingState: viewModel.childFacingState,
                            canGoBack: viewModel.canGoBack,
                            penguinMode: viewModel.characterMode,
                            showReadyPopup: viewModel.showReadyPopup,
                            askInkyduState: viewModel.askInkyduState,
                            fallbackChoices: viewModel.fallbackChoices,
                            storyID: viewModel.currentStoryID,
                            wordTimings: viewModel.currentPageWordTimings,
                            narrationPlaybackTime: viewModel.narrationPlaybackTime,
                            currentPageIndex: viewModel.currentPageIndex,
                            totalPageCount: viewModel.totalPageCount,
                            huntTarget: viewModel.huntTarget,
                            isHuntHintVisible: viewModel.isHuntHintVisible,
                            isHuntFallback: viewModel.isHuntFallback,
                            onHuntTap: { x, y in viewModel.tapHunt(x: x, y: y) },
                            onMascotTap: { viewModel.tapMascotToContinue() },
                            onRepeatTap: {
                                viewModel.replayCurrentPage()
                            },
                            onPausePlayTap: {
                                viewModel.togglePausePlay()
                            },
                            onReadyTap: {
                                viewModel.beginStoryPlayback()
                            },
                            onReturnToLibrary: {
                                viewModel.returnToLibrary()
                            },
                            onBackTap: {
                                viewModel.moveToPreviousPage()
                            },
                            onForwardTap: {
                                viewModel.moveToNextPage()
                            },
                            onAskInkyduTap: {
                                if viewModel.askInkyduState == .idle {
                                    viewModel.tapAskInkydu()
                                } else {
                                    viewModel.endAskInkyduConversation()
                                }
                            },
                            onChoiceSelected: { choice in
                                viewModel.selectFallbackChoice(choice)
                            }
                        )
                        .id(page.id)
                        // Soft storybook fade between pages — no dramatic animation, and
                        // skipped entirely under Reduce Motion (item #25E).
                        .transition(reduceMotion ? .identity : .opacity.animation(.easeInOut(duration: 0.35)))
                        .onAppear {
                            OrientationLock.set(.landscape)
                        }
                    }

                case .end:
                    EndScreen(
                        isGuideMouthOpen: viewModel.isNarrationMouthOpen,
                        onGuideTap: { viewModel.tapGuide(.end) },
                        onReadAgain: { viewModel.restartCurrentStory() },
                        onChooseAnotherStory: { viewModel.openLibrary() }
                    )
                    .onAppear {
                        OrientationLock.set(.portrait)
                    }
                }

                #if DEBUG
                // Developer-only debug overlay toggle: triple-tap a fixed corner. Off by
                // default, never visible to a child — this is how the developer verifies
                // the mic pipeline is actually working on device (see #4 in the fix that
                // added this). Independent of app stage so it works everywhere.
                VStack {
                    HStack {
                        Spacer()
                        Color.clear
                            .frame(width: 60, height: 60)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 3) {
                                isDebugOverlayVisible.toggle()
                            }
                    }
                    Spacer()
                }
                .zIndex(30)
                .accessibilityHidden(true)

                if isDebugOverlayVisible {
                    DebugOverlayView(
                        isOnline: viewModel.isOnline,
                        microphonePermissionDescription: viewModel.debugMicrophonePermissionDescription,
                        connectionStateDescription: viewModel.debugConnectionStateDescription,
                        connectionStageDescription: viewModel.connectionStage.rawValue,
                        agentStateDescription: viewModel.debugAgentStateDescription,
                        audioModeDescription: viewModel.debugAudioModeDescription,
                        audioSessionDescription: viewModel.debugAudioSessionDescription,
                        childFacingState: viewModel.childFacingState,
                        currentStoryID: viewModel.currentStoryID,
                        currentPageID: viewModel.currentPage?.id,
                        currentInteractionTypeDescription: viewModel.debugCurrentInteractionTypeDescription,
                        narrationCurrentTime: viewModel.narrationPlaybackTime,
                        narrationDuration: viewModel.narrationManager.duration,
                        highlightedWordIndex: viewModel.debugHighlightedWordIndex,
                        usedLocalNarrationFallback: viewModel.lastNarrationUsedLocalFallback,
                        lastSanitizedElevenLabsError: viewModel.lastSanitizedElevenLabsError,
                        lastAudioErrorDescription: viewModel.debugLastAudioErrorDescription,
                        connectionTestStatus: viewModel.debugConnectionTestStatus,
                        audioInputTestStatus: viewModel.debugAudioInputTestStatus,
                        lastEngineDebugSnapshot: viewModel.lastEngineDebugSnapshot,
                        onTestConnection: {
                            Task { await viewModel.debugTestElevenLabsConnection() }
                        },
                        onTestAudioInput: {
                            Task { await viewModel.debugTestAudioInputOnly() }
                        }
                    )
                    .zIndex(31)
                }
                #endif
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        #if DEBUG
        .onAppear {
            // Reproducible screenshots of the real story UI, without opening a mic
            // or making a paid/network call. Absent from release builds.
            if ProcessInfo.processInfo.environment["INKYDU_PREVIEW_STAGE"] == "library" {
                viewModel.openLibrary()
            } else if ProcessInfo.processInfo.environment["INKYDU_PREVIEW_STAGE"] == "end" {
                viewModel.appStage = .end
            } else if let id = ProcessInfo.processInfo.environment["INKYDU_PREVIEW_STORY"],
               StoryCatalog.entries.contains(where: { $0.id == id && $0.isAvailable }) {
                viewModel.startBook(named: id)
                viewModel.debugJumpToPage(id: ProcessInfo.processInfo.environment["INKYDU_PREVIEW_PAGE"] ?? "1")
                viewModel.showReadyPopup = false
                if ProcessInfo.processInfo.environment["INKYDU_PREVIEW_HUNT"] == "1" {
                    viewModel.debugPreviewHuntHint()
                } else if ProcessInfo.processInfo.environment["INKYDU_PREVIEW_NARRATE"] == "1" {
                    // CI walkthrough recording: play this page's bundled narration so
                    // the read-along highlight runs. Mic is muted first so the scene
                    // never opens a listening turn; still no network (no backend URL).
                    if !viewModel.isMicrophoneMuted { viewModel.toggleMicrophoneMuted() }
                    viewModel.beginStoryPlayback()
                }
            }
        }
        #endif
    }
}

struct LaunchScreen: View {
    let onGuideTap: () -> Void
    let onStart: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()

                // Aspect-fit, not fill+offset — the old fill+offset hack cropped the art
                // on aspect ratios it wasn't tuned for (e.g. iPad's shorter, wider
                // portrait shape vs. iPhone's tall narrow one). Aspect-fit shows the whole
                // image on every device, per docs/Inkydu_Overview.md's "identical layout,
                // scaling proportionally" rule.
                Button(action: onGuideTap) {
                    Image("inkyduLaunch")
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .ignoresSafeArea()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Inkydu, your story guide")
                .accessibilityHint("Hear how to open your library. Tap again to stop.")

                VStack {
                    Spacer()

                    // Large tap target, always fully on-screen: proportional bottom
                    // padding with a floor so it can't crowd the edge on a short frame.
                    Button("My Library") {
                        onStart()
                    }
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 18)
                    .background(
                        RoundedRectangle(cornerRadius: 18)
                            .fill(Color.blue.opacity(0.82))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(Color.white.opacity(0.7), lineWidth: 2)
                    )
                    .shadow(radius: 8)
                    .padding(.bottom, max(geometry.size.height * 0.12, 40))
                }
            }
        }
    }
}

struct LibraryScreen: View {
    let isGuideMouthOpen: Bool
    let onGuideTap: () -> Void
    let onConnectionGuideTap: () -> Void
    let onStopGuide: () -> Void
    let onBookTap: (StoryCatalogEntry) -> Void
    @State private var showConnectionSetup = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.78, green: 0.91, blue: 1.0),
                    Color(red: 0.90, green: 0.98, blue: 0.86),
                    Color(red: 1.0, green: 0.95, blue: 0.78)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Text("My Library")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color(red: 0.23, green: 0.42, blue: 0.86))
                    .padding(.top, 28)
                    .padding(.bottom, 20)

                // A ScrollView, not a fixed VStack of rows — the previous layout put one
                // catalog entry per fixed row with no way to scroll, so any entry past the
                // visible rows (e.g. story7, 7th in the catalog) was simply unreachable on
                // a phone-sized screen. Only ever shows isAvailable entries; unavailable
                // ones (no art yet) are omitted entirely rather than shown as blank
                // placeholder slots.
                LibraryShelf(onBookTap: onBookTap)
                HStack(alignment: .bottom) {
                    Button("Classroom connection") {
                        onStopGuide()
                        showConnectionSetup = true
                    }
                    .font(.body)
                    .frame(minHeight: 44)
                    Spacer()
                    InkyduGuideButton(isMouthOpen: isGuideMouthOpen, size: 84, action: onGuideTap)
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
        .sheet(isPresented: $showConnectionSetup) {
            ClassroomConnectionSetup(isGuideMouthOpen: isGuideMouthOpen,
                onGuideTap: onConnectionGuideTap, onStopGuide: onStopGuide)
        }
    }
}

/// Adult-only setup, reachable from the library before handing over the device.
private struct ClassroomConnectionSetup: View {
    let isGuideMouthOpen: Bool
    let onGuideTap: () -> Void
    let onStopGuide: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var code = ""
    @State private var connection = BackendCredentialStore.read()
    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                if let connection {
                    Section("Connected classroom device") {
                        Text(connection.baseURL.host ?? "")
                        Text("Device ID: \(connection.deviceID)")
                            .textSelection(.enabled)
                        Text("Give this ID to your administrator to revoke this device.")
                        Button("Remove connection", role: .destructive) {
                            do {
                                try BackendCredentialStore.remove()
                                self.connection = nil
                                message = "Connection removed from this device. Your administrator can revoke its access."
                            } catch { message = "Could not remove the connection. Please try again." }
                        }
                    }
                }
                Section("Set up with your administrator") {
                    Text("Enter the server address and single-use setup code supplied by your classroom administrator. Codes expire after 15 minutes.")
                    TextField("https://your-classroom-server", text: $server)
                        .accessibilityLabel("Classroom server address")
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Setup code", text: $code)
                        .accessibilityLabel("Single-use setup code")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(isWorking ? "Connecting…" : "Connect device") {
                        isWorking = true
                        message = nil
                        Task { @MainActor in
                            defer { isWorking = false; code = "" }
                            do {
                                try await InkyduBackendClient.enroll(baseURL: server, code: code)
                                connection = BackendCredentialStore.read()
                                message = "Device connected."
                            } catch {
                                message = "Could not connect. Check the address and ask your administrator for a fresh code."
                            }
                        }
                    }
                    .disabled(isWorking || code.isEmpty || InkyduBackendClient.validBaseURL(server) == nil)
                }
                if let message { Text(message).accessibilityAddTraits(.updatesFrequently) }
            }
            .disabled(isWorking)
            .navigationTitle("Classroom connection")
            .safeAreaInset(edge: .bottom, alignment: .trailing) {
                InkyduGuideButton(isMouthOpen: isGuideMouthOpen, size: 84, action: onGuideTap)
                    .padding(.trailing, 22)
                    .padding(.bottom, 8)
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.disabled(isWorking)
            } }
        }
        .interactiveDismissDisabled(isWorking)
        .onDisappear(perform: onStopGuide)
    }
}

struct LibraryShelf: View {
    let onBookTap: (StoryCatalogEntry) -> Void

    // Only ever shows real, tappable books — a story with no approved art yet just
    // doesn't appear, rather than rendering as an anonymous blank slot a child could
    // tap with no result.
    private var availableEntries: [StoryCatalogEntry] {
        StoryCatalog.entries.filter(\.isAvailable)
    }

    private let columns = [
        GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 22)
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 26) {
                ForEach(availableEntries) { entry in
                    bookCard(entry: entry)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func bookCard(entry: StoryCatalogEntry) -> some View {
        Button(action: { onBookTap(entry) }) {
            VStack(spacing: 10) {
                Image(uiImage: StoryArtwork.image(named: entry.coverImageName) ?? UIImage())
                    .resizable()
                    .aspectRatio(132.0 / 84.0, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: 90)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white.opacity(0.9), lineWidth: 3)
                    )
                    .shadow(radius: 8)

                Text(entry.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(Color(red: 0.21, green: 0.39, blue: 0.82))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.title)
        .accessibilityHint("Open this story")
    }
}

struct EndScreen: View {
    let isGuideMouthOpen: Bool
    let onGuideTap: () -> Void
    let onReadAgain: () -> Void
    let onChooseAnotherStory: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sparkleAppeared = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !reduceMotion {
                CompletionSparkles(appeared: sparkleAppeared)
            }

            ScrollView {
              VStack(spacing: 24) {
                Spacer()

                InkyduGuideButton(isMouthOpen: isGuideMouthOpen, size: 180, action: onGuideTap)

                Text("The End!")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                VStack(spacing: 14) {
                    Button("Read Again", action: onReadAgain)
                        .font(.title2.bold())
                        .buttonStyle(.borderedProminent)

                    Button("Choose Another Story", action: onChooseAnotherStory)
                        .font(.title3.bold())
                        .buttonStyle(.bordered)
                        .tint(.white)
                }

                Spacer()
            }
            .padding()
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear {
            Haptics.success()
            sparkleAppeared = true
        }
    }
}

// Tasteful, non-overstimulating completion sparkle (item #25G) — a handful of soft
// star glyphs that gently fade in and drift, nothing resembling a game reward screen
// (no points/coins/confetti bursts). Skipped entirely under Reduce Motion.
private struct CompletionSparkles: View {
    let appeared: Bool

    private let positions: [(x: CGFloat, y: CGFloat, delay: Double)] = [
        (0.18, 0.22, 0.0), (0.82, 0.18, 0.25), (0.12, 0.68, 0.5),
        (0.88, 0.7, 0.15), (0.5, 0.12, 0.35), (0.5, 0.85, 0.6)
    ]

    var body: some View {
        GeometryReader { geometry in
            ForEach(0..<positions.count, id: \.self) { index in
                let position = positions[index]
                Image(systemName: "sparkle")
                    .font(.system(size: 22))
                    .foregroundStyle(.yellow.opacity(0.85))
                    .position(x: geometry.size.width * position.x, y: geometry.size.height * position.y)
                    .opacity(appeared ? 0.9 : 0)
                    .scaleEffect(appeared ? 1.0 : 0.4)
                    .animation(
                        .easeOut(duration: 0.9).delay(position.delay),
                        value: appeared
                    )
            }
        }
        .allowsHitTesting(false)
    }
}

struct StoryScreen: View {
    let page: StoryPage
    let isNarrationActive: Bool
    let isNarrationPaused: Bool
    let isNarrationMouthOpen: Bool
    let childFacingState: ChildFacingState
    let canGoBack: Bool
    let penguinMode: PenguinAnimationMode
    let showReadyPopup: Bool
    let askInkyduState: StoryConversationState
    let fallbackChoices: [String]
    let storyID: String?
    let wordTimings: [WordTiming]?
    let narrationPlaybackTime: TimeInterval
    let currentPageIndex: Int
    let totalPageCount: Int
    let huntTarget: HuntTarget?
    let isHuntHintVisible: Bool
    let isHuntFallback: Bool
    let onHuntTap: (Double, Double) -> Void
    let onMascotTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let onRepeatTap: () -> Void
    let onPausePlayTap: () -> Void
    let onReadyTap: () -> Void
    let onReturnToLibrary: () -> Void
    let onBackTap: () -> Void
    let onForwardTap: () -> Void
    let onAskInkyduTap: () -> Void
    let onChoiceSelected: (String) -> Void

    private var pausePlayIconName: String {
        if isNarrationPaused {
            return "play.fill"
        }
        return isNarrationActive ? "pause.fill" : "play.fill"
    }

    var body: some View {
        GeometryReader { geometry in
            let smallerDimension = min(geometry.size.width, geometry.size.height)
            let mascotSize = MascotMetrics.size(forSmallerScreenDimension: smallerDimension)
            let askWidth = dynamicTypeSize.isAccessibilitySize ? geometry.size.width * 0.42 : 220.0
            // Landscape phones need room for the notch/Dynamic Island. The root
            // intentionally ignores safe areas so the illustration can fill its frame.
            let edgeInset = smallerDimension < 600 ? 64.0 : 20.0
            let isHunting = huntTarget != nil
            // Keep every authored hunt target visible and tappable, including those
            // near the bottom/right of the spread. The penguin stays bottom-trailing.
            let huntFooter = max(mascotSize + 8, dynamicTypeSize.isAccessibilitySize ? 200.0 : 100.0)
            let artworkHeight = isHunting ? max(1, geometry.size.height - huntFooter) : geometry.size.height
            let playbackBottom = isHunting && dynamicTypeSize.isAccessibilitySize ? 128.0 : 42.0

            ZStack {
                ZStack {
                    // Storybook-toned fallback for a page with no illustration.
                    Color(red: 0.98, green: 0.94, blue: 0.86).ignoresSafeArea()

                    // Fill the space around the whole spread with a static, softly
                    // blurred copy of the same art. It never intercepts hunt taps or
                    // appears as another VoiceOver element.
                    if let imageName = page.imageName, !imageName.isEmpty,
                       let backdrop = StoryArtwork.backdrop(named: imageName) {
                        Color.clear
                            .overlay {
                                Image(uiImage: backdrop)
                                    .resizable()
                                    .interpolation(.medium)
                                    .scaledToFill()
                                    .blur(radius: 18, opaque: true)
                                    .overlay(Color.black.opacity(0.15))
                            }
                            .clipped()
                            .ignoresSafeArea()
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }

                    // "Full-bleed" here means the illustration dominates the screen with zero
                    // competing chrome, NOT literal edge-to-edge cropping — see CLAUDE.md's
                    // invariant 4 note for why. The books have different aspect ratios;
                    // filling the screen would crop printed text or edge hunt targets.
                    // Only the backdrop fills; the actual spread stays aspect-fit and
                    // active hunts retain their separate control footer.
                    if let imageName = page.imageName, !imageName.isEmpty {
                        Image(uiImage: StoryArtwork.image(named: imageName) ?? UIImage())
                            .resizable()
                            .scaledToFit()
                            .frame(width: geometry.size.width, height: artworkHeight)
                            .ignoresSafeArea()
                            .accessibilityHidden(true)
                            .overlay {
                                if let target = huntTarget, let image = StoryArtwork.image(named: imageName) {
                                    let scale = min(geometry.size.width / image.size.width, artworkHeight / image.size.height)
                                    let width = image.size.width * scale
                                    let height = image.size.height * scale
                                    ZStack {
                                        Color.clear.contentShape(Rectangle())
                                            .onTapGesture { location in
                                                onHuntTap(location.x / width, location.y / height)
                                            }
                                        if isHuntHintVisible {
                                            Circle()
                                                .fill(Color.yellow.opacity(0.22))
                                                .overlay(Circle().stroke(Color.yellow.opacity(0.8), lineWidth: 3))
                                                .frame(width: max(44, width * target.radius * 2), height: max(44, height * target.radius * 2))
                                                .position(x: width * target.x, y: height * target.y)
                                                .allowsHitTesting(false)
                                                .transition(reduceMotion ? .identity : .opacity)
                                        }
                                    }
                                    .frame(width: width, height: height)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("Find Oinky in the illustration")
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction { onHuntTap(target.x, target.y) }
                                }
                            }
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    }

                    // Synchronized app-rendered read-along runs for all three supported
                    // stories (story/story2/story7). Bunnyfield/Mountain Music illustrations
                    // already have narration text printed into the art pixels — this card is
                    // intentionally the same treatment for all three rather than a second,
                    // differently-styled overlay, so it reads clearly as "the active reading
                    // aid" without trying to visually merge with or replace the decorative
                    // baked-in text. It's fine that both are visible at once.
                    //
                    // The caption hugs a short sentence and caps long/large text at 28%
                    // of the viewport. Scrolling keeps AX text reachable without covering
                    // controls, and resets only when narration reaches a new sentence.
                    if !page.narration.isEmpty && huntTarget == nil {
                        let caption = ReadAlongTextView(text: page.narration, timings: wordTimings,
                                                        currentPlaybackTime: narrationPlaybackTime)
                        VStack {
                            Spacer()
                            ScrollViewReader { proxy in
                                ScrollView {
                                    caption.id("caption-start")
                                }
                                .scrollBounceBehavior(.basedOnSize)
                                .onChange(of: caption.visibleSentenceText) {
                                    proxy.scrollTo("caption-start", anchor: .top)
                                }
                            }
                            .frame(maxHeight: geometry.size.height * 0.28)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 18)
                                    .fill(Color(red: 0.99, green: 0.95, blue: 0.87).opacity(0.92))
                            )
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, max(36, edgeInset))
                            .padding(.trailing, max(askWidth + 24, mascotSize + 160))
                            .padding(.bottom, 108)
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .zIndex(1)
                    }

                    // Invisible long-press in a fixed corner is still the teacher's session-
                    // exit/dev test path (docs/DECISIONS.md #6) — but it is no longer the
                    // ONLY way to reach the library. See the icon-only home control below,
                    // restored per CLAUDE.md's corrected invariant 4 reading: icon-only,
                    // non-text, story-world fallback controls (arrow/home/mic indicator) are
                    // sanctioned, not "next/home buttons" in the sense the original
                    // invariant meant to forbid.
                    VStack {
                        HStack {
                            Color.clear
                                .frame(width: mascotSize, height: mascotSize)
                                .contentShape(Rectangle())
                                .onLongPressGesture(minimumDuration: 1.0) {
                                    onReturnToLibrary()
                                }

                            Spacer()
                        }

                        Spacer()
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .zIndex(3)
                    .accessibilityHidden(true)

                    if !showReadyPopup {
                        VStack {
                            Spacer()

                            HStack(alignment: .bottom, spacing: 16) {
                                Spacer(minLength: 20)

                                // Mascot fixed bottom-trailing, thumb size on both phone and
                                // tablet, never repositioned (invariant 4 — see CLAUDE.md for
                                // the bottom-trailing choice). Size is proportional to the
                                // screen's smaller dimension, not a hardcoded absolute.
                                Button(action: onMascotTap) {
                                    InkyduCharacterView(
                                        mode: penguinMode,
                                        isMouthOpen: isNarrationMouthOpen,
                                        size: mascotSize
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(!isHuntFallback)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(isHuntFallback ? "Continue reading" : "Inkydu")
                                .accessibilityHidden(!isHuntFallback)
                                .padding(.trailing, 18)
                            }
                        }
                    }

                    // Icon-only forward/back, always visible and finger-sized on both phone
                    // and tablet (soft, low-contrast, storybook-styled — not the high-
                    // contrast OutlinedSymbol used for the bottom playback row). This is the
                    // visual fallback control docs/Inkydu_Overview.md's "Visual Fallback
                    // Controls" section explicitly sanctions ("Arrow icon -> tap to move
                    // forward") — deleting it entirely was the wrong resolution of the "no
                    // next buttons" reading.
                    if !showReadyPopup {
                        HStack {
                            StorybookControlButton(systemName: "chevron.left", isEnabled: canGoBack, action: onBackTap)
                                .padding(.leading, edgeInset)

                            if !isHunting { Spacer() }

                            StorybookControlButton(systemName: "chevron.right", isEnabled: true, action: onForwardTap)
                                .padding(.trailing, isHunting ? 0 : edgeInset)
                        }
                        .padding(.bottom, isHunting ? playbackBottom : 0)
                        .frame(width: geometry.size.width, height: geometry.size.height,
                               alignment: isHunting ? .bottomLeading : .center)
                        // The scrollable AX caption is taller than the normal sentence
                        // card. Keep navigation above it rather than over its first line.
                        .offset(y: !isHunting && dynamicTypeSize.isAccessibilitySize ? -geometry.size.height * 0.22 : 0)
                        .zIndex(4)
                    }

                    VStack {
                        Spacer()

                        HStack(spacing: 18) {
                            StorybookControlButton(systemName: "house.fill", isEnabled: true, action: onReturnToLibrary)

                            Button(action: onRepeatTap) {
                                OutlinedSymbol(
                                    systemName: "arrow.clockwise",
                                    size: 20,
                                    padding: 10
                                )
                                .frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel("Read this page again")

                            Button(action: onPausePlayTap) {
                                OutlinedSymbol(
                                    systemName: pausePlayIconName,
                                    size: 20,
                                    padding: 10
                                )
                                .frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel(isNarrationPaused ? "Resume reading" : "Pause reading")
                        }
                        .padding(.bottom, playbackBottom)
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .zIndex(2)

                    // "Ask Inkydu" — the ONE child-facing conversational control (CLAUDE.md
                    // invariant 4's explicit, product-owner-approved exception: a real text
                    // label, not an icon standing in for a word). Physical testing showed an
                    // icon-only mic button wasn't discoverable, and a second MicStatusButton
                    // icon in the playback row read as a competing control — both are gone;
                    // this single labeled button is the only microphone-shaped affordance on
                    // the story screen now.
                    if !showReadyPopup {
                        VStack {
                            Spacer()
                            HStack(alignment: .bottom, spacing: 0) {
                                Spacer()
                                AskInkyduButton(
                                    childFacingState: childFacingState,
                                    askInkyduState: askInkyduState,
                                    action: onAskInkyduTap
                                )
                                .frame(maxWidth: askWidth)
                                .padding(.trailing, isHunting ? mascotSize + 24 : 12)
                                .padding(.bottom, isHunting ? 14 : mascotSize + 14)
                            }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .zIndex(5)
                    }
                }
                .accessibilityHidden(showReadyPopup || !fallbackChoices.isEmpty)

                if showReadyPopup {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .zIndex(8)

                    ReadyPopup(onReadyTap: onReadyTap)
                        .frame(maxHeight: geometry.size.height - 32)
                        .padding(.horizontal, 32)
                        .accessibilityAddTraits(.isModal)
                        .zIndex(9)
                }

                // Large touch-only fallback answer buttons — appears after a second
                // unclear/silent attempt (or when listening simply isn't available), so
                // no structured question ever dead-ends without a way to finish it.
                if !fallbackChoices.isEmpty {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .zIndex(8)

                    FallbackChoicesCard(choices: fallbackChoices, onChoiceSelected: onChoiceSelected)
                        .frame(maxHeight: geometry.size.height - 32)
                        .padding(.horizontal, 32)
                        .accessibilityAddTraits(.isModal)
                        .zIndex(9)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
    }
}

// Soft, low-contrast, storybook-styled icon control — used for forward/back/home.
// Deliberately gentler than OutlinedSymbol (which needs to read clearly against busy
// story art for the playback row); these read as "part of the story world" rather than
// app chrome, per docs/Inkydu_Overview.md. Always rendered (never conditionally hidden)
// and sized well above Apple's 44pt minimum tap target on both iPhone and iPad.
struct StorybookControlButton: View {
    let systemName: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color(red: 0.35, green: 0.26, blue: 0.16).opacity(isEnabled ? 0.6 : 0.28))
                .frame(width: 48, height: 48)
                .background(
                    Circle()
                        .fill(Color.white.opacity(isEnabled ? 0.55 : 0.32))
                )
        }
        .disabled(!isEnabled)
        .contentShape(Circle())
        .accessibilityLabel(systemName == "house.fill" ? "Return to library" : (systemName == "chevron.left" ? "Previous page" : "Next page"))
    }
}

// The subtle bottom mic indicator + mute toggle in one control (docs/Inkydu_Overview.md
// "UI Design Principle": idle/listening/thinking, icon/shape only, no text). Reads the
// one unified ChildFacingState (item #9) rather than combining separate booleans itself.
// The ONE child-facing conversational control (final-ask-inkydu-flow item #2). A real
// text label ("Ask Inkydu"), not an icon standing in for a word — CLAUDE.md invariant
// 4 was explicitly updated to sanction this: physical testing showed an icon-only mic
// button wasn't discoverable, and a separate MicStatusButton icon in the playback row
// read as a second, competing microphone control. Both problems are fixed by having
// exactly one button whose own label always names the current state (item #29's five
// visual states), so nothing else needs to look mic-shaped.
struct AskInkyduButton: View {
    let childFacingState: ChildFacingState
    let askInkyduState: StoryConversationState
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    private var isInteractive: Bool {
        AskInkyduButtonPresentation.isInteractive(childFacingState: childFacingState, askInkyduState: askInkyduState)
    }

    private var label: String {
        AskInkyduButtonPresentation.label(for: childFacingState)
    }

    private var iconName: String {
        AskInkyduButtonPresentation.iconName(for: childFacingState)
    }

    private var backgroundColor: Color {
        switch childFacingState {
        case .listening: return Color(red: 0.98, green: 0.42, blue: 0.32)
        case .preparing, .thinking: return Color(red: 0.85, green: 0.55, blue: 0.35)
        default: return Color(red: 1.0, green: 0.55, blue: 0.32)
        }
    }

    var body: some View {
        Button(action: {
            guard isInteractive else { return }
            Haptics.impact(.light)
            action()
        }) {
            HStack(spacing: 10) {
                Image(systemName: iconName)
                    .font(.system(size: 20, weight: .bold))
                Text(label)
                    .font(.system(.headline, design: .rounded).bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color(red: 0.16, green: 0.08, blue: 0.04))
            .padding(.horizontal, 22)
            .padding(.vertical, 15)
            .background(Capsule().fill(backgroundColor))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .opacity(isInteractive ? 1.0 : 0.65)
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .accessibilityLabel("Ask Inkydu")
        .accessibilityValue(label)
        // Subtle breathing pulse only while reading and nothing else is already
        // happening — never distracting, never running once any other state already
        // communicates activity (item #25A).
        .scaleEffect(!reduceMotion && childFacingState == .speaking && askInkyduState == .idle && breathe ? 1.05 : 1.0)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
    }
}

// Tiny, child-friendly page progress — dots, never a score or page numbers (item #25F).
struct PageProgressDots: View {
    let currentIndex: Int
    let total: Int

    private let maxVisibleDots = 12

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<min(total, maxVisibleDots), id: \.self) { index in
                Circle()
                    .fill(Color.white.opacity(index == currentIndex ? 0.95 : 0.4))
                    .frame(width: index == currentIndex ? 8 : 6, height: index == currentIndex ? 8 : 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.black.opacity(0.18)))
        .allowsHitTesting(false)
    }
}

struct FallbackChoicesCard: View {
    let choices: [String]
    let onChoiceSelected: (String) -> Void

    var body: some View {
        ScrollView {
          VStack(spacing: 18) {
            Image("inkyduMouthClosed")
                .resizable()
                .scaledToFit()
                .frame(width: 100, height: 100)
                .accessibilityHidden(true)

            Text("Tap your answer")
                .font(.title.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(.black)

            ForEach(choices, id: \.self) { choice in
                Button(choice) {
                    Haptics.impact(.light)
                    onChoiceSelected(choice)
                }
                .font(.title2.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: 460)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 30))
        .shadow(radius: 18)
    }
}

struct ReadyPopup: View {
    let onReadyTap: () -> Void

    var body: some View {
        ScrollView {
          VStack(spacing: 18) {
            Image("inkyduMouthClosed")
                .resizable()
                .scaledToFit()
                .frame(width: 130, height: 130)
                .accessibilityHidden(true)

            Text("Ready to Read?")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(.black)

            Text("Inkydu will read, listen, and talk with you.")
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.black.opacity(0.74))

            Button("Let's Go!") {
                onReadyTap()
            }
            .font(.title3.bold())
            .buttonStyle(.borderedProminent)
        }
        .padding(28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: 460)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 30))
        .shadow(radius: 18)
    }
}

// Tiny fake outline for SF Symbols so controls stay readable on busy art
struct OutlinedSymbol: View {
    let systemName: String
    let size: CGFloat
    let padding: CGFloat

    var body: some View {
        ZStack {
            symbol(color: .black, x: -0.6, y: 0)
            symbol(color: .black, x: 0.6, y: 0)
            symbol(color: .black, x: 0, y: -0.6)
            symbol(color: .black, x: 0, y: 0.6)
            symbol(color: .white, x: 0, y: 0)
        }
        .padding(padding)
    }

    private func symbol(color: Color, x: CGFloat, y: CGFloat) -> some View {
        Image(systemName: systemName)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .offset(x: x, y: y)
    }
}

/// Developer-only diagnostic overlay — toggled by a triple-tap on a fixed corner
/// (`ContentView.body`), off by default, never shown to a child. This is the only place
/// any technical/engine-classification state is rendered as text; every other screen in
/// the app follows invariant 4 (no text to the child) and this overlay simply isn't part
/// of the child-facing product surface.
///
/// Rebuilt (final-ux-stabilization item #22) to show the actual live online pipeline —
/// ElevenLabs connection/agent state, audio mode, network reachability — instead of the
/// legacy on-device speech-recognition fields that no longer reflect what's actually
/// running. Deliberately never shows child transcript text, even here.
struct DebugOverlayView: View {
    let isOnline: Bool
    let microphonePermissionDescription: String
    let connectionStateDescription: String
    let connectionStageDescription: String
    let agentStateDescription: String
    let audioModeDescription: String
    let audioSessionDescription: String
    let childFacingState: ChildFacingState
    let currentStoryID: String?
    let currentPageID: String?
    let currentInteractionTypeDescription: String
    let narrationCurrentTime: TimeInterval
    let narrationDuration: TimeInterval
    let highlightedWordIndex: Int?
    let usedLocalNarrationFallback: Bool
    let lastSanitizedElevenLabsError: String?
    let lastAudioErrorDescription: String?
    let connectionTestStatus: String?
    let audioInputTestStatus: String?
    let lastEngineDebugSnapshot: String?
    let onTestConnection: () -> Void
    let onTestAudioInput: () -> Void

    // No CI step currently injects a git SHA into the built app, so this shows the
    // bundle version/build number instead — still enough to confirm "is this the build
    // I think it is" against what was just installed via TestFlight.
    private var buildVersionDescription: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("DEBUG").font(.caption.bold())
            Text("Build: \(buildVersionDescription)")
            Text("Internet: \(isOnline ? "Online" : "Offline")")
                .foregroundStyle(isOnline ? .white : .red)
            Text("Mic permission: \(microphonePermissionDescription)")
            Text("Agent ID: \(InkyduDemoConfiguration.elevenLabsAgentID) (Public Demo)")
            Text("ElevenLabs: \(connectionStateDescription)")
            Text("Ask Inkydu stage: \(connectionStageDescription)")
                .foregroundStyle(connectionStageDescription == "Failed" ? .red : .white)
            Text("Agent: \(agentStateDescription)")
            Text("Audio mode: \(audioModeDescription)")
            Text("Audio session: \(audioSessionDescription)")
            Text("Child-facing state: \(String(describing: childFacingState))")
            Text("Story: \(currentStoryID ?? "(none)")  Page: \(currentPageID ?? "(none)")")
            Text("Interaction: \(currentInteractionTypeDescription)")
            Text("Narration: \(String(format: "%.1f", narrationCurrentTime))s / \(String(format: "%.1f", narrationDuration))s")
            Text("Highlighted word index: \(highlightedWordIndex.map(String.init) ?? "(none)")")
            if usedLocalNarrationFallback {
                Text("⚠ Last line used local AVSpeechSynthesizer, not Sarah audio")
                    .foregroundStyle(.orange)
            }
            if let lastSanitizedElevenLabsError {
                Text("Last ElevenLabs error: \(lastSanitizedElevenLabsError)")
                    .foregroundStyle(.red)
            }
            if let lastAudioErrorDescription {
                Text("Last audio OSStatus: \(lastAudioErrorDescription)")
                    .foregroundStyle(.red)
            }
            Text("Last turn: \(lastEngineDebugSnapshot ?? "(none)")")

            Button("Test Audio Input", action: onTestAudioInput)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.top, 6)

            if let audioInputTestStatus {
                Text(audioInputTestStatus)
                    .foregroundStyle(.yellow)
            }

            Button("Test ElevenLabs Connection", action: onTestConnection)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.top, 6)

            if let connectionTestStatus {
                Text(connectionTestStatus)
                    .foregroundStyle(.cyan)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(.white)
        .padding(10)
        .background(Color.black.opacity(0.78))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#Preview {
    ContentView()
}
