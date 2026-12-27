import SwiftUI

/// The options every app has, as sections of a form. Used for one app and for the settings.
struct OptionSections: View {
    @Binding var options: SigningOptions
    /// Nil in the settings.
    var app: AppInfo?

    var body: some View {
        Section {
            Picker("Appearance", selection: $options.appearance) {
                Text("Original").tag(SigningOptions.Appearance.original)
                Text("Light").tag(SigningOptions.Appearance.light)
                Text("Dark").tag(SigningOptions.Appearance.dark)
            }
            Picker(selection: $options.liquidGlass) {
                Text("Original").tag(SigningOptions.LiquidGlass.original)
                Text("On").tag(SigningOptions.LiquidGlass.on)
                Text("Off").tag(SigningOptions.LiquidGlass.off)
            } label: { label("Liquid Glass", "The design of iOS 26. Does not work with every app.") }
        } header: { Text("Look") }
        Section("Features") {
            Toggle("Show documents in the Files app", isOn: $options.fileSharing)
            Toggle("Open documents with the system browser", isOn: $options.documentBrowser)
            Toggle("Allow 120 Hz", isOn: $options.promotion)
            Toggle("Game Mode", isOn: $options.gameMode)
            Toggle("Always full screen on iPad", isOn: $options.fullscreen)
        }
        Section("Removal") {
            Toggle("Install on any device model", isOn: $options.anyDevice)
            if app?.hasWatch != false { Toggle("Remove watch app", isOn: $options.noWatch) }
            Toggle(isOn: $options.noURLSchemes) { label("Remove URL schemes", "Links no longer open the app.") }
            Toggle(isOn: $options.noProfile) {
                label("Leave out the provisioning profile", "The app cannot tell that it was re-signed. It only installs on devices that already have the profile.")
            }
            .disabled(!options.needsCertificate)
        }
        Section("Tweaks") {
            Picker("Load path", selection: $options.injectPath) {
                Text(verbatim: "@rpath").tag(SigningOptions.InjectPath.rpath)
                Text(verbatim: "@executable_path").tag(SigningOptions.InjectPath.executable)
            }
            Picker("Folder for dylibs", selection: $options.injectFolder) {
                Text("Frameworks").tag(SigningOptions.InjectFolder.frameworks)
                Text("App folder").tag(SigningOptions.InjectFolder.app)
            }
            Toggle("Also load tweaks in app extensions", isOn: $options.injectExtensions)
            Toggle(isOn: $options.elleKit) { label("Replace Substrate with ElleKit", "If the app already contains CydiaSubstrate.") }
        }
        Section("Signing") {
            Picker(selection: $options.signature) {
                Text("With certificate").tag(SigningOptions.Signature.certificate)
                Text("Ad hoc").tag(SigningOptions.Signature.adhoc)
                Text("None, only save changes").tag(SigningOptions.Signature.none)
            } label: {
                label("Signature", options.needsCertificate ? nil : "iOS does not install the app like this. Use it for jailbroken devices or to sign it elsewhere.")
            }
            Toggle("Move the imported app to the Trash afterwards", isOn: $options.removeOriginal)
        }
    }

    private func label(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

/// All options for one app.
struct OptionsSheet: View {
    @Environment(Store.self) private var store
    @Binding var draft: Draft

    var body: some View {
        FormSheet(title: "All Options") {
            OptionSections(options: $draft.options, app: draft.app)
            Section {
                LabeledContent("File") {
                    HStack {
                        Text(draft.entitlements?.lastPathComponent ?? "From the certificate").lineLimit(1).truncationMode(.middle)
                        if draft.entitlements != nil { Button("Remove") { draft.entitlements = nil } }
                        Button("Choose…") { store.chooseEntitlements() }
                    }
                }
                .disabled(draft.options.signature == .none)
            } header: { Text("Entitlements") } footer: {
                Text("The app only installs if the profile allows everything in the file.").foregroundStyle(.secondary)
            }
        }
    }
}

/// Parts of the app that can be left out. What is on stays in the app.
struct ContentsSheet: View {
    @Binding var draft: Draft
    let contents: Contents

    var body: some View {
        FormSheet(title: "Contents") {
            Section {
                ForEach(contents.dylibs, id: \.self) { row($0, in: $draft.removedDylibs) }
                if contents.dylibs.isEmpty { Text("None").foregroundStyle(.secondary) }
            } header: { Text("Loaded at Launch") } footer: {
                Text("\(contents.systemDylibs) system libraries are not shown.").foregroundStyle(.secondary)
            }
            if !contents.frameworks.isEmpty {
                Section {
                    ForEach(contents.frameworks, id: \.self) { row($0, in: $draft.removedFiles) }
                } header: { Text("Frameworks") } footer: {
                    Text("If you turn off a framework that is loaded at launch, turn it off there too.").foregroundStyle(.secondary)
                }
            }
            if !contents.plugins.isEmpty {
                Section("Extensions") {
                    ForEach(contents.plugins, id: \.self) { row($0, in: $draft.removedFiles) }
                }
                .disabled(draft.noExtensions)
            }
        }
    }

    private func row(_ item: String, in removed: Binding<Set<String>>) -> some View {
        Toggle(isOn: Binding(get: { !removed.wrappedValue.contains(item) }, set: { on in
            if on { removed.wrappedValue.remove(item) } else { removed.wrappedValue.insert(item) }
        })) { Text(verbatim: item).lineLimit(1).truncationMode(.middle).help(item) }
    }
}

struct FormSheet<Content: View>: View {
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).padding(.top, 18)
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .toggleStyle(Switch(color: accent))
            HStack {
                Spacer()
                Button("Done") { dismiss() }.prominent().pill().keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 540, height: 600)
        .onExitCommand { dismiss() }
    }
}

/// `tint` on the whole form would also fill its buttons.
struct Switch: ToggleStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(color)
    }
}

// MARK: - Settings

/// What every app starts with.
struct SettingsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        let defaults = Bindable(store).defaults
        TabView {
            Tab("Signing Options", systemImage: "slider.horizontal.3") {
                Form {
                    OptionSections(options: defaults.options)
                    Section {
                        Button("Reset to Standard") { store.defaults.options = SigningOptions() }
                            .disabled(store.defaults.options == SigningOptions())
                    }
                }
                .formStyle(.grouped)
            }
            Tab("Names & Bundle IDs", systemImage: "character.textbox") {
                Form {
                    Section("App Names") {
                        TextField("Prefix", text: defaults.prefix)
                        TextField("Suffix", text: defaults.suffix)
                    }
                    Replacements(title: "Other Names", original: "Name", items: defaults.names)
                    Replacements(title: "Other Bundle IDs", original: "Bundle ID", items: defaults.bundleIDs)
                    Section {
                        Toggle("PPQ protection", isOn: defaults.ppqProtection)
                        if store.defaults.ppqProtection {
                            LabeledContent("Added to the bundle ID") {
                                HStack {
                                    TextField("Added to the bundle ID", text: Binding(get: { store.defaults.ppqSuffix }, set: {
                                        store.defaults.ppqSuffix = $0.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
                                    }))
                                    .labelsHidden()
                                    Button("New", systemImage: "arrow.clockwise") { store.defaults.ppqSuffix = SigningDefaults.randomSuffix() }
                                        .labelStyle(.iconOnly).help("Make a new one")
                                }
                            }
                        }
                    } header: { Text("Protection") } footer: {
                        Text("Apple checks apps signed with some certificates. For these, Sign changes the bundle ID, so your Apple Account is not flagged.")
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
            }
        }
        .toggleStyle(Switch(color: .brand))
        .titleBar()
        .frame(width: 560, height: 620)
    }
}

private struct Replacements: View {
    let title: String, original: String
    @Binding var items: [String: String]
    @State private var key = ""
    @State private var value = ""

    var body: some View {
        Section(title) {
            ForEach(items.sorted { $0.key < $1.key }, id: \.key) { item in
                LabeledContent {
                    HStack {
                        Text(verbatim: item.value).textSelection(.enabled)
                        Button("Remove", systemImage: "minus.circle") { items[item.key] = nil }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(item.key)")
                    }
                } label: { Text(verbatim: item.key) }
            }
            HStack {
                TextField(original, text: $key, prompt: Text(original)).labelsHidden()
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Replacement", text: $value, prompt: Text("Replacement")).labelsHidden().onSubmit(add)
                Button("Add", action: add).disabled(key.trimmed.isEmpty || value.trimmed.isEmpty)
            }
        }
    }

    private func add() {
        guard !key.trimmed.isEmpty, !value.trimmed.isEmpty else { return }
        items[key.trimmed] = value.trimmed
        (key, value) = ("", "")
    }
}
