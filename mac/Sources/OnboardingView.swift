import SwiftUI

struct OnboardingView: View {
    @Environment(Store.self) private var store
    let setup: Setup
    @State private var dropping = false

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 0) {
                    Emblem(step: setup.step).padding(.bottom, 24)
                    page.id(setup.step).transition(.blurReplace)
                }
                .frame(maxWidth: 480)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) { StepBar(setup: setup) }
        .background { Ambience(image: NSApp.applicationIconImage) }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .dropDestination(for: URL.self) { urls, _ in
            guard setup.step == .certificate else { return false }
            urls.forEach(store.addCertificate)
            return true
        } isTargeted: { dropping = $0 && setup.step == .certificate }
    }

    private var page: some View {
        VStack(spacing: 0) {
            Text(setup.title).font(.title.weight(.semibold))
            Text(setup.text)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            Group {
                switch setup.step {
                case .welcome: EmptyView()
                case .tools: Tools(setup: setup)
                case .library: Places(setup: setup)
                case .certificate: Certificates(dropping: dropping)
                case .extras: Extras(setup: setup)
                case .ready: Summary(setup: setup)
                }
            }
            .padding(.top, 24)
            if let problem = setup.problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.callout).foregroundStyle(.red).padding(.top, 14).transition(.opacity)
            }
        }
    }
}

private extension Setup {
    var title: String {
        switch step {
        case .welcome: "Welcome to Sign"
        case .tools: python == .missing || python == .waiting ? "One thing is missing" : "What Sign needs"
        case .library: "A place for your files"
        case .certificate: "Add your certificate"
        case .extras: "Useful extras"
        case .ready: "You’re all set"
        }
    }

    var text: String {
        switch step {
        case .welcome: "Sign your own apps and install them on your iPhone and iPad."
        case .tools: "Nearly everything is included. The rest comes from Apple."
        case .library: "Certificates, tweaks and signed apps stay together in one folder."
        case .certificate: "Drop a .p12 file together with its .mobileprovision, a folder or a ZIP."
        case .extras: "All of this is optional. You find it again in the Sign menu."
        case .ready: "Drop an IPA file anywhere in the window to sign it."
        }
    }
}

// MARK: - Frame

/// The app icon at both ends, and in between one glass tile whose symbol changes.
private struct Emblem: View {
    let step: Setup.Step

    private var symbol: String? {
        switch step {
        case .welcome, .ready: nil
        case .tools: "checklist"
        case .library: "folder"
        case .certificate: "checkmark.seal"
        case .extras: "sparkles"
        }
    }

    var body: some View {
        ZStack {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 46, weight: .ultraLight))
                    .foregroundStyle(.tint)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 104, height: 104)
                    .glassEffect(.regular, in: .rect(cornerRadius: 26))
                    .transition(.blurReplace)
            } else {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128)
                    .transition(.blurReplace)
            }
        }
        .frame(height: step == .welcome || step == .ready ? 128 : 104)
        .accessibilityHidden(true)
    }
}

private struct StepBar: View {
    @Environment(Store.self) private var store
    let setup: Setup

    var body: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(Setup.Step.allCases, id: \.self) { step in
                    Capsule()
                        .fill(step == setup.step ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                        .frame(width: step == setup.step ? 20 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(setup.step.rawValue + 1) of \(Setup.Step.allCases.count)")
            HStack {
                if setup.step != .welcome {
                    Button { setup.back() } label: { Image(systemName: "chevron.left").frame(width: 16, height: 20) }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .disabled(setup.busy)
                        .help("Back")
                        .accessibilityLabel("Back")
                        .transition(.blurReplace)
                } else if setup.canClose {
                    Button("Close") { store.finishSetup() }
                        .buttonStyle(.glass)
                        .keyboardShortcut(.cancelAction)
                        .transition(.blurReplace)
                }
                Spacer()
                Button { setup.next() } label: {
                    ZStack {
                        Text(label).fontWeight(.semibold).opacity(setup.busy ? 0 : 1).contentTransition(.opacity)
                        if setup.busy { ProgressView().controlSize(.small) }
                    }
                    .frame(minWidth: 88)
                }
                .prominent()
                .keyboardShortcut(.defaultAction)
                .disabled(!setup.canContinue)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 28)
    }

    private var label: String {
        switch setup.step {
        case .welcome: "Get Started"
        case .certificate where store.identities.isEmpty: "Skip for Now"
        case .ready: "Start Signing"
        default: "Continue"
        }
    }
}

// MARK: - Rows

private struct Rows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row
                    if row.id != rows.last?.id { Divider().padding(.leading, 62) }
                }
            }
        }
        .surface()
    }
}

private struct Row<Trailing: View>: View {
    let title: String, symbol: String, detail: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 20, weight: .light)).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct Done: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .accessibilityLabel("Ready")
    }
}

// MARK: - Steps

private struct Tools: View {
    let setup: Setup

    var body: some View {
        Rows {
            Row(title: "Python", symbol: "chevron.left.forwardslash.chevron.right", detail: python) {
                state(setup.python) { Button(setup.python == .waiting ? "Try Again" : "Install") { setup.installPython() } }
            }
            Row(title: "Signing engine", symbol: "signature", detail: text(setup.engine, missing: "Damaged. Install Sign again.")) {
                state(setup.engine) { EmptyView() }
            }
            Row(title: "Secure link", symbol: "qrcode", detail: text(setup.tunnel, missing: "Damaged. Install Sign again.")) {
                state(setup.tunnel) { EmptyView() }
            }
            Row(title: "Xcode", symbol: "hammer",
                detail: text(setup.xcode, missing: "Optional. Installs apps by cable or Wi‑Fi, without a QR code.")) {
                state(setup.xcode) { Button("Get Xcode") { setup.getXcode() } }
            }
        }
        .task {
            while !Task.isCancelled {
                await setup.checkTools()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var python: String {
        setup.python == .waiting ? "Follow the installer. This continues by itself."
            : text(setup.python, missing: "Part of Apple’s free Command Line Tools.")
    }

    private func text(_ check: Setup.Check, missing: String) -> String {
        switch check {
        case .checking: "Checking"
        case .ready(let text): text
        case .missing, .waiting: missing
        }
    }

    @ViewBuilder private func state(_ check: Setup.Check, @ViewBuilder action: () -> some View) -> some View {
        switch check {
        case .checking: ProgressView().controlSize(.small)
        case .ready: Done()
        case .missing: action().buttonStyle(.glass).pill()
        case .waiting:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                action().buttonStyle(.glass).pill()
            }
        }
    }
}

private struct Places: View {
    let setup: Setup

    var body: some View {
        Rows {
            if let folder = setup.existing, folder.exists {
                choice(.keep(folder), "Keep using your folder", "folder", folder.short + found)
                choice(.copy(folder), "Copy it into Sign", "square.on.square", "Works without that folder. The originals stay where they are.")
            } else {
                choice(.mac, "On this Mac", "internaldrive", "Sign takes care of it. Best for most people.")
            }
            Button { setup.chooseFolder() } label: {
                Row(title: "Another folder…", symbol: "externaldrive", detail: custom?.short ?? "For example on an external drive.") {
                    mark(custom != nil)
                }
            }
            .buttonStyle(.plain)
        }
        .disabled(setup.busy)
    }

    private var found: String {
        guard let text = setup.contents?.text, !text.isEmpty else { return "" }
        return "\n" + text
    }

    private var custom: URL? { if case .folder(let url) = setup.place { url } else { nil } }

    private func choice(_ place: Setup.Place, _ title: String, _ symbol: String, _ detail: String) -> some View {
        Button { withAnimation(.snappy) { setup.place = place } } label: {
            Row(title: title, symbol: symbol, detail: detail) { mark(setup.place == place) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(setup.place == place ? .isSelected : [])
    }

    private func mark(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
            .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
            .contentTransition(.symbolEffect(.replace))
    }
}

private struct Certificates: View {
    @Environment(Store.self) private var store
    let dropping: Bool

    var body: some View {
        VStack(spacing: 14) {
            if !store.identities.isEmpty || !store.incomplete.isEmpty {
                Rows {
                    ForEach(store.identities.prefix(3)) { identity in
                        Row(title: identity.owner, symbol: "checkmark.seal",
                            detail: identity.problem.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "For \(store.deviceNames(identity))") {
                            if identity.problem == nil { Done() } else {
                                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.red)
                            }
                        }
                    }
                    ForEach(store.incomplete.prefix(2)) { Unlock(key: $0) }
                }
                .transition(.blurReplace)
            }
            Button { store.chooseCertificate() } label: {
                Label(store.identities.isEmpty ? "Drop here, or click to choose" : "Add another", systemImage: "plus")
                    .foregroundStyle(dropping ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(maxWidth: .infinity)
                    .frame(height: store.identities.isEmpty && store.incomplete.isEmpty ? 132 : 56)
                    .background(.tint.opacity(dropping ? 0.08 : 0), in: .rect(cornerRadius: 20))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(dropping ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                          style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .animation(.snappy, value: dropping)
        }
    }
}

private struct Unlock: View {
    @Environment(Store.self) private var store
    let key: IncompleteKey
    @State private var password = ""
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        Row(title: key.name, symbol: key.locked ? "lock" : "questionmark",
            detail: problem ?? (key.locked ? "Enter the password to use it" : "The matching .mobileprovision is missing")) {
            if key.locked {
                SecureField("Password", text: $password).textFieldStyle(.roundedBorder).frame(width: 120).onSubmit(unlock)
                Button("Unlock", action: unlock).buttonStyle(.glass).pill().disabled(busy)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func unlock() {
        guard !busy else { return }
        busy = true
        Task {
            problem = await store.unlock(key, password: password)
            busy = false
        }
    }
}

private struct Extras: View {
    let setup: Setup

    var body: some View {
        Rows {
            Row(title: "Terminal command", symbol: "terminal", detail: command) {
                switch setup.command {
                case .installed: Done()
                case .missing: Button("Install") { setup.installCommand() }.buttonStyle(.glass).pill().disabled(!Command.isPossible)
                case .other: Button("Replace") { setup.installCommand() }.buttonStyle(.glass).pill().disabled(!Command.isPossible)
                case .blocked: EmptyView()
                }
            }
            if setup.command == .installed, setup.onPath == false {
                Row(title: "Find it in Terminal", symbol: "point.topleft.down.to.point.bottomright.curvepath", detail: path) {
                    if Command.profile != nil { Button("Add") { setup.addToPath() }.buttonStyle(.glass).pill() }
                }
            }
            Row(title: "Open IPA files with Sign", symbol: "arrow.down.app", detail: "Double-click an app in Finder to sign it.") {
                if setup.opensApps { Done() } else { Button("Turn On") { setup.openApps() }.buttonStyle(.glass).pill() }
            }
        }
        .disabled(setup.busy)
        .task { await setup.checkExtras() }
    }

    private var command: String {
        switch setup.command {
        case .installed: "Type sign in Terminal to use the same library there."
        case .blocked: "~/.local/bin/sign belongs to another program."
        case _ where !Command.isPossible: "Move Sign to your Applications folder first."
        case .missing: "Use Sign in Terminal by typing sign."
        case .other(let target): "Now opens \(target.short)"
        }
    }

    private var path: String {
        if let profile = Command.profile { "Adds ~/.local/bin to your PATH in \(profile.short)" }
        else { "Add ~/.local/bin to the PATH of your shell." }
    }
}

private struct Summary: View {
    @Environment(Store.self) private var store
    let setup: Setup

    var body: some View {
        Rows {
            Row(title: "Library", symbol: "folder", detail: Runtime.library.path == Runtime.support.path ? "On this Mac" : Runtime.library.short) {
                Done()
            }
            Row(title: "Certificate", symbol: "checkmark.seal",
                detail: store.identity.map { "\($0.owner), for \(store.deviceNames($0))" } ?? "Not added yet. Drop it into the window at any time.") {
                if store.identity != nil { Done() }
            }
            Row(title: "Devices", symbol: "ipad.and.iphone", detail: devices) {
                if !store.devices.isEmpty { Done() }
            }
        }
    }

    private var devices: String {
        if !store.canInstallDirectly { return "Install with the QR code." }
        if store.devices.isEmpty { return "Connect your iPhone by cable once and tap Trust." }
        return store.devices.map(\.name).joined(separator: ", ")
    }
}
