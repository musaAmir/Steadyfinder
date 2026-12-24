import SwiftUI

struct ContentView: View {
    @EnvironmentObject var windowManager: FinderWindowManager
    @State private var selectedTab = 0

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(nsColor: .underPageBackgroundColor),
                    Color(nsColor: .controlAccentColor).opacity(0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 20) {
                // Header
                HeaderView()
                    .environmentObject(windowManager)

                if !windowManager.hasAccessibilityAccess {
                    AccessibilityBanner()
                }

                HStack(spacing: 18) {
                    SidebarView(selectedTab: $selectedTab)

                    VStack(alignment: .leading, spacing: 14) {
                        // Tab Picker
                        Picker("Section", selection: $selectedTab) {
                            Text("Size").tag(0)
                            Text("Position").tag(1)
                            Text("Options").tag(2)
                        }
                        .pickerStyle(.segmented)

                        // Tab Content
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                switch selectedTab {
                                case 0:
                                    SizeTabView()
                                        .environmentObject(windowManager)
                                case 1:
                                    PositionTabView()
                                        .environmentObject(windowManager)
                                default:
                                    OptionsTabView()
                                        .environmentObject(windowManager)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                        .scrollIndicators(.hidden)
                    }
                    .padding(16)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )
                }

                // Footer
                FooterView()
                    .environmentObject(windowManager)
            }
            .padding(24)
            .frame(width: 760, height: 620)
        }
    }
}

// MARK: - Header View

struct HeaderView: View {
    @EnvironmentObject var windowManager: FinderWindowManager

    private var statusText: String {
        guard windowManager.hasAccessibilityAccess else { return "Needs Accessibility access" }
        return windowManager.isEnabled ? "Active" : "Paused"
    }

    private var statusColor: Color {
        guard windowManager.hasAccessibilityAccess else { return .orange }
        return windowManager.isEnabled ? .green : .secondary.opacity(0.3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 4) {
                    Text("SteadyFinder")
                        .font(.system(size: 20, weight: .semibold))

                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)

                        Text(statusText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Toggle("Enabled", isOn: $windowManager.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Text("Set your default Finder window size, position, and quick actions.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Accessibility Banner

struct AccessibilityBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)

            Text("SteadyFinder can't move Finder windows until you allow it under Accessibility.")
                .font(.system(size: 12))

            Spacer()

            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .cardStyle()
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Binding var selectedTab: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sections")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)

            SidebarTabButton(
                title: "Size",
                subtitle: "Dimensions & presets",
                systemImage: "rectangle.expand.vertical",
                tag: 0,
                selectedTab: $selectedTab
            )

            SidebarTabButton(
                title: "Position",
                subtitle: "Screen placement",
                systemImage: "square.grid.3x3",
                tag: 1,
                selectedTab: $selectedTab
            )

            SidebarTabButton(
                title: "Options",
                subtitle: "Shortcuts & behavior",
                systemImage: "gearshape",
                tag: 2,
                selectedTab: $selectedTab
            )

            Spacer()
        }
        .padding(14)
        .frame(width: 210)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

struct SidebarTabButton: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tag: Int
    @Binding var selectedTab: Int

    private var isSelected: Bool {
        selectedTab == tag
    }

    var body: some View {
        Button {
            selectedTab = tag
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                        .frame(width: 30, height: 30)
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        isSelected ? Color.accentColor.opacity(0.6) : Color.white.opacity(0.06),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.15), value: isSelected)
    }
}

// MARK: - Number Field

/// A text field for a number. The number is used when typing stops, so windows don't jump
/// around for every digit, and a number the setting can't hold is never used.
struct NumberField: View {
    let placeholder: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 70)
                .focused($isFocused)
                .onAppear(perform: showValue)
                .onChange(of: value) { showValue() }
                .onChange(of: isFocused) { if !isFocused { finish() } }
                .onSubmit(finish)
                .task(id: text) {
                    guard (try? await Task.sleep(for: .milliseconds(600))) != nil else { return }
                    useText()
                }

            Text("px")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    private func showValue() {
        text = String(Int(value))
    }

    private func useText() {
        if let number = SettingNumber.parse(text, in: range), number != value.rounded(.towardZero) {
            value = number
        }
    }

    private func finish() {
        useText()
        showValue()
    }
}

// MARK: - Size Tab

struct SizeTabView: View {
    @EnvironmentObject var windowManager: FinderWindowManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Window Size Section
            VStack(alignment: .leading, spacing: 12) {
                Label("Window Dimensions", systemImage: "rectangle.dashed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Width")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        NumberField(placeholder: "900", value: $windowManager.windowWidth, range: SettingNumber.size)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Height")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        NumberField(placeholder: "600", value: $windowManager.windowHeight, range: SettingNumber.size)
                    }

                    Spacer()
                }
            }
            .cardStyle()

            // Presets
            VStack(alignment: .leading, spacing: 12) {
                Label("Quick Presets", systemImage: "square.grid.2x2")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    PresetButton(title: "Small", subtitle: "700×450", width: 700, height: 450, manager: windowManager)
                    PresetButton(title: "Medium", subtitle: "900×600", width: 900, height: 600, manager: windowManager)
                    PresetButton(title: "Large", subtitle: "1200×800", width: 1200, height: 800, manager: windowManager)
                }
            }
            .cardStyle()

            // Capture current window
            Button {
                windowManager.captureCurrentWindowSettings()
            } label: {
                Label("Use Current Finder Window Size and Position", systemImage: "camera.viewfinder")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)

            Spacer()
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Position Tab

struct PositionTabView: View {
    @EnvironmentObject var windowManager: FinderWindowManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Position Selection
            VStack(alignment: .leading, spacing: 12) {
                Label("Window Position", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                Picker("Position", selection: $windowManager.windowPosition) {
                    ForEach(WindowPosition.allCases, id: \.self) { position in
                        Text(position.displayName).tag(position)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Toggle("Cascade windows so they don't cover each other", isOn: $windowManager.cascadeWindows)
                    .font(.system(size: 13))
                    .disabled(windowManager.windowPosition == .dontChange)
            }
            .cardStyle()

            // Custom Position
            if windowManager.windowPosition == .custom {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Custom Coordinates", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("X")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)

                            NumberField(placeholder: "100", value: $windowManager.customX, range: SettingNumber.coordinate)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Y")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)

                            NumberField(placeholder: "100", value: $windowManager.customY, range: SettingNumber.coordinate)
                        }

                        Spacer()
                    }
                }
                .cardStyle()
            }

            // Position preview
            PositionPreviewView(position: windowManager.windowPosition)
                .frame(height: 120)

            Spacer()
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Position Preview

struct PositionPreviewView: View {
    let position: WindowPosition

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Preview", systemImage: "display")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            GeometryReader { geo in
                ZStack {
                    // Screen
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                        )

                    // Window position indicator
                    if position != .dontChange {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.blue.opacity(0.3))
                            .frame(width: geo.size.width * 0.3, height: geo.size.height * 0.4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2)
                                    .stroke(Color.blue, lineWidth: 1.5)
                            )
                            .position(windowPosition(in: geo.size))
                    }
                }
            }
        }
        .cardStyle()
    }

    private func windowPosition(in size: CGSize) -> CGPoint {
        let windowWidth = size.width * 0.3
        let windowHeight = size.height * 0.4
        let padding: CGFloat = 10

        switch position {
        case .dontChange:
            return CGPoint(x: size.width / 2, y: size.height / 2)
        case .center:
            return CGPoint(x: size.width / 2, y: size.height / 2)
        case .topLeft:
            return CGPoint(x: padding + windowWidth / 2, y: padding + windowHeight / 2)
        case .topRight:
            return CGPoint(x: size.width - padding - windowWidth / 2, y: padding + windowHeight / 2)
        case .bottomLeft:
            return CGPoint(x: padding + windowWidth / 2, y: size.height - padding - windowHeight / 2)
        case .bottomRight:
            return CGPoint(x: size.width - padding - windowWidth / 2, y: size.height - padding - windowHeight / 2)
        case .custom:
            return CGPoint(x: size.width / 3, y: size.height / 3)
        }
    }
}

// MARK: - Options Tab

struct OptionsTabView: View {
    @EnvironmentObject var windowManager: FinderWindowManager
    @State private var showingQuitConfirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Behavior
            VStack(alignment: .leading, spacing: 12) {
                Label("Behavior", systemImage: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Apply to new Finder windows automatically", isOn: $windowManager.applyOnNewWindows)
                        .font(.system(size: 13))

                    Toggle("Launch at login", isOn: $windowManager.launchAtLogin)
                        .font(.system(size: 13))

                    Toggle("Show menu bar icon", isOn: $windowManager.showMenuBarIcon)
                        .font(.system(size: 13))
                }
            }
            .cardStyle()

            // Keyboard Shortcut
            VStack(alignment: .leading, spacing: 12) {
                Label("Keyboard Shortcut", systemImage: "keyboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack {
                    Toggle("Enable global shortcut", isOn: $windowManager.globalShortcutEnabled)
                        .font(.system(size: 13))

                    Spacer()

                    if windowManager.globalShortcutEnabled {
                        Text("⌃⌘F")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.2))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .cardStyle()

            // Finder Actions
            VStack(alignment: .leading, spacing: 12) {
                Label("Finder Actions", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button {
                        windowManager.openNewFinderWindow()
                    } label: {
                        Label("New Window", systemImage: "plus.rectangle")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)

                    Button {
                        windowManager.relaunchFinder()
                    } label: {
                        Label("Relaunch Finder", systemImage: "arrow.clockwise")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                }
            }
            .cardStyle()

            Spacer()

            // Quit Button
            HStack {
                Spacer()
                Button("Quit SteadyFinder") {
                    showingQuitConfirm = true
                }
                .buttonStyle(.bordered)
                .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 12)
        .alert("Quit SteadyFinder?", isPresented: $showingQuitConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Quit", role: .destructive) {
                NSApp.terminate(nil)
            }
        } message: {
            Text("Finder windows will no longer be automatically resized.")
        }
    }
}

// MARK: - Footer View

struct FooterView: View {
    @EnvironmentObject var windowManager: FinderWindowManager

    var body: some View {
        HStack {
            Button {
                windowManager.applyToAllFinderWindows()
            } label: {
                Label("Apply Now", systemImage: "checkmark.circle")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!windowManager.isEnabled)

            if let notice = windowManager.notice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Text("v1.0")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Card Style

private struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
    }
}

private extension View {
    func cardStyle() -> some View {
        modifier(CardStyle())
    }
}

// MARK: - Preset Button

struct PresetButton: View {
    let title: String
    let subtitle: String
    let width: CGFloat
    let height: CGFloat
    @ObservedObject var manager: FinderWindowManager

    var isSelected: Bool {
        manager.windowWidth == width && manager.windowHeight == height
    }

    var body: some View {
        Button {
            manager.changeSettings {
                manager.windowWidth = width
                manager.windowHeight = height
            }
        } label: {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? .blue : nil)
    }
}

#Preview {
    ContentView()
        .environmentObject(FinderWindowManager.shared)
}
