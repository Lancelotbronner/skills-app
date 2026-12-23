import SwiftUI

struct SettingsView: View {
	@AppStorage(AppSettings.descriptionLanguageModeKey) private var descriptionLanguageModeRaw = DescriptionLanguageMode.system.rawValue
	@AppStorage(AppSettings.manualDescriptionLocaleKey) private var manualDescriptionLocale = AppSettings.descriptionLanguageOptions.first?.localeIdentifier ?? "en"

	var body: some View {
		Form {
			Section("Description Language") {
				LabeledContent("Mode") {
					Picker("Mode", selection: $descriptionLanguageModeRaw) {
						ForEach(DescriptionLanguageMode.allCases, id: \.rawValue) { mode in
							Text(mode.displayName).tag(mode.rawValue)
						}
					}
					.pickerStyle(.menu)
					.labelsHidden()
					.frame(width: 220)
				}

				if DescriptionLanguageMode(rawValue: descriptionLanguageModeRaw) == .manual {
					LabeledContent("Language") {
						Picker("Language", selection: $manualDescriptionLocale) {
							ForEach(AppSettings.descriptionLanguageOptions) { option in
								Text(option.label).tag(option.localeIdentifier)
							}
						}
						.pickerStyle(.menu)
						.labelsHidden()
						.frame(width: 220)
					}
					LabeledContent("") {
						Text("Pick the display language for translated skill descriptions.")
							.font(.caption)
							.foregroundStyle(.secondary)
							.frame(width: 280, alignment: .leading)
					}
				} else {
					LabeledContent("Language") {
						Text(Locale.autoupdatingCurrent.localizedString(forIdentifier: Locale.autoupdatingCurrent.identifier) ?? Locale.autoupdatingCurrent.identifier)
							.frame(width: 280)
					}
				}
			}
		}
		.formStyle(.grouped)
		.frame(width: 500)
		.padding()
		.navigationTitle("Settings")
	}
}

#Preview {
	SettingsView()
}
