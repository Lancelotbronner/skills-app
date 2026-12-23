import SwiftUI

/// Picker for adding a skill to a collection or creating a collection.
struct CollectionPickerSheet: View {
	let collections: [CollectionRecord]
	let onPick: (CollectionRecord) -> Void
	let onCreate: (String) -> Void

	@Environment(\.dismiss) private var dismiss
	@State private var isNamingPresented = false
	@State private var newName = ""

	var body: some View {
		NavigationStack {
			List {
				ForEach(collections, id: \.id) { collection in
					Button {
						onPick(collection)
						dismiss()
					} label: {
						HStack {
							Image(systemName: "folder")
							Text(collection.name)
							Spacer()
							Text("\(collection.memberSkillIDs.count) skills")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
					}
					.buttonStyle(.plain)
				}
				Button {
					isNamingPresented = true
				} label: {
					Label("Create Collection…", systemImage: "plus")
				}
				.buttonStyle(.plain)
			}
			.navigationTitle("Add to Collection")
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
			}
		}
		.frame(width: 360, height: 420)
		.alert("Create Collection", isPresented: $isNamingPresented) {
			TextField("Collection Name", text: $newName)
			Button("Create") {
				onCreate(newName)
				newName = ""
				dismiss()
			}
			Button("Cancel", role: .cancel) { newName = "" }
		}
	}
}

#Preview("Add to Collection") {
	CollectionPickerSheet(
		collections: [CollectionRecord(name: "Web"), CollectionRecord(name: "SwiftUI")],
		onPick: { _ in },
		onCreate: { _ in }
	)
}
