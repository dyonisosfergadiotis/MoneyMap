import SwiftUI

struct AccountSheetView: View {
    var onDone: () -> Void

    @State private var isAutoPassDetectionOn: Bool = true
    @State private var isAutoArchiveOn: Bool = false

    var body: some View {
        NavigationStack {
            List {
                // Profil
                Section {
                    HStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(.secondary.opacity(0.15))
                                .frame(width: 64, height: 64)
                            Image(systemName: "person.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("dino")
                                .font(.title3.weight(.semibold))
                            Text("Wird zur Personalisierung deiner Pässe verwendet")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer()

                        Button("Bearbeiten") {
                            // TODO: Profil bearbeiten Action
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("Profil")
                }

                // Einstellungen – kann bei Bedarf durch eine bestehende SettingsView ersetzt werden
                Section {
                    Toggle("Automatische Pass-Erkennung", isOn: $isAutoPassDetectionOn)
                    Toggle("Automatisches Archiv", isOn: $isAutoArchiveOn)
                } header: {
                    Text("Verarbeitung")
                }

                Section {
                    Button {
                        // TODO: Debug-Protokolle exportieren
                    } label: {
                        Label("Debug-Protokolle exportieren", systemImage: "square.and.arrow.up")
                    }

                    Button(role: .destructive) {
                        // TODO: Debug-Protokolle löschen
                    } label: {
                        Label("Debug-Protokolle löschen", systemImage: "trash")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Debug")
                } footer: {
                    Text("Debug-Protokolle enthalten Extraktionsdetails, die bei der Diagnose von Problemen helfen.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                // App-Informationen
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersionString())
                            .foregroundStyle(.secondary)
                    }
                    NavigationLink("Impressum") {
                        Text("Impressum")
                            .navigationTitle("Impressum")
                    }
                    NavigationLink("Nutzungsbedingungen") {
                        Text("Nutzungsbedingungen")
                            .navigationTitle("Nutzungsbedingungen")
                    }
                    NavigationLink("Datenschutz") {
                        Text("Datenschutz")
                            .navigationTitle("Datenschutz")
                    }
                } header: {
                    Text("Info")
                }
            }
            .navigationTitle("Einstellungen")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fertig") {
                        onDone()
                    }
                    .bold()
                }
            }
        }
        .presentationDetents([.large])
    }

    private func appVersionString() -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        return "\(version) (\(build))"
    }
}

#Preview {
    AccountSheetView(onDone: {})
}
