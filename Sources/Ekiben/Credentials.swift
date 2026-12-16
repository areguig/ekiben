import EkibenCore
import SwiftUI

/// API keys and tokens, kept in the Keychain under a name. Widgets refer to the name; the value is only ever written,
/// never shown again, and reaches an approved command in its environment.
struct CredentialsPage: View {
    let model: AppModel
    @State private var adding = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                if model.credentialReferences.isEmpty {
                    Text("None yet. Widgets that need an API key or token ask for one when you add them.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.credentialReferences, id: \.self) { reference in
                    LabeledContent {
                        Button("Remove", role: .destructive) { problem = model.removeCredential(reference: reference) }
                    } label: {
                        Label(reference, systemImage: "key").monospaced()
                    }
                }
                HStack {
                    Spacer()
                    Button("Add…") { adding = true }
                }
            } header: {
                Text("Keys and Tokens")
            } footer: {
                Text("Stored in your Keychain. Widgets name a key, never contain it; it's passed only to commands you approved, and kept out of reports and agent replies.")
                    .settingsFooter()
            }
            if let problem { ProblemLine(text: problem) }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $adding) {
            NewCredential(model: model) { _ in adding = false }
        }
    }
}

/// Name a new key and paste its value. The value field is secure and is cleared when the sheet closes.
struct NewCredential: View {
    let model: AppModel
    var suggested = ""
    let done: (String?) -> Void
    @State private var name = ""
    @State private var value = ""
    @State private var problem: String?

    private var cleanName: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a Key or Token").font(.headline)
            Form {
                TextField("Name", text: $name, prompt: Text("e.g. alpha-vantage"))
                SecureField("Value", text: $value, prompt: Text("Paste the key"))
            }
            .formStyle(.columns)
            Text("Only you see this window. Ekiben saves the value to your Keychain and won't show it again.")
                .font(.caption).foregroundStyle(.secondary)
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { value = ""; done(nil) }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    problem = model.saveCredential(reference: cleanName, value: value)
                    if problem == nil { value = ""; done(cleanName) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(cleanName.isEmpty || value.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { name = suggested }
    }
}

/// Picks which saved key a widget uses, or adds one on the spot.
struct CredentialPicker: View {
    let model: AppModel
    let title: String
    var suggested = ""
    @Binding var reference: String
    @State private var adding = false

    var body: some View {
        HStack {
            Picker(title, selection: $reference) {
                Text("Choose…").tag("")
                ForEach(model.credentialReferences, id: \.self) { Text($0).tag($0) }
                if !reference.isEmpty, !model.credentialReferences.contains(reference) {
                    Text("\(reference) (not saved)").tag(reference)
                }
            }
            Button("Add Key…") { adding = true }
                .help("Paste a key you got from the provider. Ekiben keeps it in your Keychain.")
        }
        .sheet(isPresented: $adding) {
            NewCredential(model: model, suggested: suggested) { saved in
                if let saved { reference = saved }
                adding = false
            }
        }
    }
}
