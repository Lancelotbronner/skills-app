import SwiftUI

extension ContentView {
	var linkedWorkspaceAgents: [AgentDefinition] {
		let ids = Set(linkedAgentWorkspaceIDs.split(separator: ",").map(String.init))
		return detectedAgents.filter { ids.contains($0.id) }
	}

	func linkAgentWorkspace(_ agent: AgentDefinition) {
		var ids = Set(linkedAgentWorkspaceIDs.split(separator: ",").map(String.init))
		ids.insert(agent.id)
		linkedAgentWorkspaceIDs = ids.sorted().joined(separator: ",")
		selectedFilter = .agent(agent.displayName)
	}

	@ViewBuilder
	var splitView: some View {
		if usesWorkspaceSplit {
			NavigationSplitView(columnVisibility: $columnVisibility) {
				sidebarColumn
			} detail: {
				if case .collection = selectedFilter {
					primaryColumn
						.inspector(isPresented: inspectorPresented) {
							detailContent
								.inspectorColumnWidth(min: 320, ideal: 380, max: 520)
						}
				} else {
					primaryColumn
				}
			}
		} else {
			NavigationSplitView(columnVisibility: $columnVisibility) {
				sidebarColumn
			} content: {
				// Wide enough for a row's badges (Translated, Installed, source, installs).
				primaryColumn
					.navigationSplitViewColumnWidth(min: 300, ideal: 340)
			} detail: {
				detailContent
			}
		}
	}

	var sidebarColumn: some View {
		SidebarView(
			selectedFilter: Binding(
				get: { selectedFilter },
				set: { filter in
					guard !usesUIStateMatrixFixture || filter == .controlCenter else { return }
					selectedFilter = filter
				}
			),
			skills: store.skills,
			detectedAgents: detectedAgents,
			discoverableCount: store.discoverableSkillTotal,
			projectSkillCount: store.projectSkills.count,
			agentDocCount: store.agentDocs.count,
			conflictCount: store.conflicts.count,
			currentProjectURL: store.currentProjectURL,
			showsOnlyControlCenter: usesUIStateMatrixFixture,
			collections: collectionRecords.map {
				SidebarCollection(
					id: $0.id,
					name: $0.name,
					memberCount: $0.memberSkillIDs.count,
					isMounted: !$0.mountedAgentIDs.isEmpty
				)
				},
			projectWorkspaces: boundProjectRecords.map {
					SidebarProject(
						id: $0.id,
						name: URL(fileURLWithPath: $0.path).lastPathComponent,
						url: URL(fileURLWithPath: $0.path)
					)
					},
				linkedAgents: linkedWorkspaceAgents,
			onOpenProjectWorkspace: { project in
				Task {
					await store.openProject(url: project.url)
					selectedFilter = .project
				}
			},
				onOpenLinkedAgent: { selectedFilter = .agent($0.displayName) },
				onChooseProjectFolder: { projectPickerPurpose = .scan },
				onScanProjects: { isProjectScanPresented = true },
				onLinkAgentWorkspace: linkAgentWorkspace
		)
		.navigationSplitViewColumnWidth(min: 200, ideal: 220)
	}

	@ViewBuilder
	var primaryColumn: some View {
		if selectedFilter == .controlCenter {
			ControlCenterView(
				collections: collectionRecords,
				skills: store.skills,
				detectedAgents: detectedAgents,
				statusFor: { store.mountStatus(collectionID: $0.id, agentID: $1) },
				projectBindingSummaryFor: { collection in
					ProjectBindingPresentationSupport.summary(
						collectionID: collection.id,
						presentations: projectBindingPresentations
					)
				},
				onOpenPresets: { selectedFilter = .presets }
			)
			} else if selectedFilter == .allAgents {
				AllAgentsView(skills: store.skills, agents: detectedAgents) { selectedFilter = .agent($0) }
			} else if selectedFilter == .presets {
				PresetsView(
					presets: collectionRecords,
					skills: store.skills,
					agents: detectedAgents,
					onCreate: { _ = createPreset(name: $0) },
					onDuplicate: duplicatePreset,
					onRename: { renameCollection($0, to: $1) },
					onDelete: { requestCollectionDeletion($0, unmountFirst: true) },
					onAddSkills: { preset, ids in
						requestCollectionMemberChange(preset, desiredMemberSkillIDs: preset.memberSkillIDs + ids)
					},
					onRemoveSkill: { preset, id in
						requestCollectionMemberChange(preset, desiredMemberSkillIDs: preset.memberSkillIDs.filter { $0 != id })
					},
					onToggleAgent: { requestSetMounted(collection: $0, agentID: $1, mount: $2) },
					onApply: applyPreset,
					onDeactivate: deactivatePreset
				)
			} else if selectedFilter == .backup {
				BackupView()
			} else if selectedFilter == .discover {
				InstallSkillsView(
					onImportFolder: { pendingImport = ImportRequest(preselected: [], initialPicker: .folder) },
					onImportArchive: { pendingImport = ImportRequest(preselected: [], initialPicker: .archive) },
					catalog: DiscoverView(
				category: store.discoverCategory,
				skills: resolvedDiscoverSkills,
				totalCount: store.discoverableSkillTotal,
				installedSkills: store.skills,
				isLoading: store.isLoadingDiscover,
				isSyncing: store.isSyncing,
				installingSkillIDs: Set(store.discoverInstallActivities.compactMap { $0.status == .running ? $0.skillID : nil }),
				selectedSkillID: $selectedDiscoverSkillID,
				onSelectCategory: { category in await store.setDiscoverCategory(category) },
				onSearch: { query in try await store.searchDiscoverableSkillsDirectory(query: query) },
				onLoadDetail: { entry in await store.loadDiscoverSkillDetail(entry) },
				onInstall: { entry in await store.installDiscoverSkill(entry) },
				onUninstall: { entry in requestDiscoverSkillDeletion(entry) },
				onRefresh: { await store.refreshDiscoverableSkillsDirectory() },
					)
			)
		} else if selectedFilter == .project {
			ProjectSkillsView(
				projectURL: store.currentProjectURL,
				skills: store.projectSkills,
				isLoading: store.isLoadingProject,
				selectedSkill: $selectedSkill,
				onPromote: { skill in await store.promoteSkill(skill) },
				projectBindings: currentProjectBindingPresentations,
				onOpenProject: { projectPickerPurpose = .scan },
				onOpenCollectionList: { selectedFilter = .controlCenter },
				onOpenCollection: openCollection,
				onReapplyProjectBinding: reapplyProjectBinding,
				onUnbindProject: unbindProjectBinding,
				onChangeProjectGitExclude: changeProjectGitExclude,
				onChooseProjectAgain: chooseProjectAgain,
				onRetryProjectBinding: { _ in
					refreshProjectBindingOverview(reportError: true)
				},
				onOpenPrivacySecurity: openPrivacySecurity
			)
		} else if selectedFilter == .agentDocs {
			AgentDocsView(
				projectURL: store.currentProjectURL,
				docs: store.agentDocs,
				statuses: store.agentDocsStatus,
				isLoading: store.isLoadingAgentDocs,
				isSyncing: store.isSyncingAgentDocs,
				selectedDoc: $selectedAgentDoc,
				onRefresh: { await store.loadAgentDocs() },
				onSync: { await store.syncAgentDocs() },
				onNew: { isNewAgentDocPresented = true },
				onTargets: { isAgentDocTargetsPresented = true },
				onOpen: { doc in store.openDocInEditor(doc) }
			)
		} else if selectedFilter == .conflicts {
			ConflictsView(
				conflicts: store.conflicts,
				selectedConflict: $selectedConflict
			)
		} else if case .collection(let id, _) = selectedFilter,
				  let collection = collectionRecords.first(where: { $0.id == id }) {
			CollectionDetailView(
				collection: collection,
				skills: store.skills,
				detectedAgents: detectedAgents,
				statusFor: { store.mountStatus(collectionID: id, agentID: $0) },
				reportFor: { store.mountReport(collectionID: id, agentID: $0) },
				isNativeRouteFor: { usesNativeRoute(collection: collection, agentID: $0) },
				projectBindings: projectBindingPresentations.filter {
					$0.collectionID == collection.id
				},
				selectedSkill: $selectedSkill,
				onRename: { name in renameCollection(collection, to: name) },
				onDelete: { requestCollectionDeletion(collection, unmountFirst: true) },
				onToggleAgent: { agentID, mount in
					requestSetMounted(collection: collection, agentID: agentID, mount: mount)
				},
				onReapply: { agentID in
					requestSetMounted(collection: collection, agentID: agentID, mount: true)
				},
				onAddMembers: { ids in
					requestCollectionMemberChange(
						collection,
						desiredMemberSkillIDs: collection.memberSkillIDs
						+ ids.filter { !collection.memberSkillIDs.contains($0) }
					)
				},
				onRemoveMember: { skill in
					requestCollectionMemberChange(
						collection,
						desiredMemberSkillIDs: collection.memberSkillIDs.filter {
							!CollectionSupport.memberID(
								$0,
								matches: skill,
								skills: store.skills
							)
						}
					)
				},
				onInstall: { skill in
					guard !usesUIStateMatrixFixture else { return }
					await store.installSkill(skill)
				},
				onUninstall: { skill in
					guard !usesUIStateMatrixFixture else { return }
					requestSkillDeletion(skill, useTrash: false)
				},
				onMoveToTrash: { skill in
					guard !usesUIStateMatrixFixture else { return }
					requestSkillDeletion(skill, useTrash: true)
				},
				onToggleStar: { skill in toggleStar(for: skill) },
				onBindToProject: {
					projectPickerPurpose = .bind(collectionID: collection.id)
				},
				onReapplyProjectBinding: reapplyProjectBinding,
				onUnbindProject: unbindProjectBinding,
				onChangeProjectGitExclude: changeProjectGitExclude,
				onChooseProjectAgain: chooseProjectAgain,
				onRetryProjectBinding: { _ in
					refreshProjectBindingOverview(reportError: true)
				},
				onOpenPrivacySecurity: openPrivacySecurity
			)
		} else if case .agent(let name) = selectedFilter {
			AgentHomeView(
				agentName: name,
				skills: store.skills,
				conflicts: store.conflicts,
				selectedSkill: $selectedSkill,
				onInstall: { skill in await store.installSkill(skill) },
				onUninstall: { skill in requestSkillDeletion(skill, useTrash: false) },
				onMoveToTrash: { skill in requestSkillDeletion(skill, useTrash: true) },
				onToggleStar: { skill in toggleStar(for: skill) },
				onShowConflicts: { selectedFilter = .conflicts }
			)
		} else {
			SkillListView(
				skills: store.skills,
				filter: selectedFilter,
				selectedSkill: $selectedSkill,
				onInstall: { skill in await store.installSkill(skill) },
				onUninstall: { skill in requestSkillDeletion(skill, useTrash: false) },
				onMoveToTrash: { skill in requestSkillDeletion(skill, useTrash: true) },
				onToggleStar: { skill in toggleStar(for: skill) },
				onAddToCollection: { skill in pendingCollectionAdd = CollectionAddRequest(skills: [skill]) },
				onAddSelectionToCollection: { skills in pendingCollectionAdd = CollectionAddRequest(skills: skills) }
			)
		}
	}

	@ViewBuilder
	var detailContent: some View {
		if selectedFilter == .discover {
			DiscoverDetailView(
				entry: selectedDiscoverSkill,
				isInstalled: selectedDiscoverSkill.map { entry in
					DiscoverLibraryMatcher.isInstalled(entry: entry, in: store.skills)
				} ?? false,
				removalNeedsPreview: {
					guard let entry = selectedDiscoverSkill,
						  case .installed(let skill) = DiscoverLibraryMatcher.match(entry: entry, in: store.skills)
							else { return false }
					return skillDeletionNeedsPreview(skill)
				},
				isInstalling: selectedDiscoverSkill.map { store.isInstallingDiscoverSkill($0) } ?? false,
				installActivities: store.orderedDiscoverInstallActivities(prioritizing: selectedDiscoverSkillID),
				onLoadDetail: { entry in await store.loadDiscoverSkillDetail(entry) },
				onInstall: { entry in await store.installDiscoverSkill(entry) },
				onUninstall: { entry in requestDiscoverSkillDeletion(entry) }
			)
		} else if selectedFilter == .agentDocs {
			AgentDocDetailView(doc: selectedAgentDoc)
		} else if selectedFilter == .conflicts {
			ConflictsDetailView(conflict: selectedConflict)
		} else {
			SkillDetailView(
				skill: currentSelectedSkill,
				onToggleStar: {
					guard let skill = currentSelectedSkill else { return }
					toggleStar(for: skill)
				},
				onPromote: { skill in
					guard !usesUIStateMatrixFixture else { return }
					await store.promoteSkill(skill)
				},
				onInstallToAgent: { skill, agentIDs in
					guard !usesUIStateMatrixFixture else { return }
					await store.installSkillToAgents(skill, agentIDs: agentIDs)
				},
				onUpdate: { skill in
					guard !usesUIStateMatrixFixture else { return }
					await store.updateSkill(skill)
				},
				onImportToLibrary: usesUIStateMatrixFixture ? nil : { skill in
					pendingImport = ImportRequest(preselected: [skill.persistenceID])
				},
				usage: currentSelectedSkill.map(skillUsage) ?? .empty,
				onOpenCollection: { id in
					if let record = collectionRecords.first(where: { $0.id == id }) {
						selectedFilter = .collection(id, name: record.name)
					}
				},
				onAddToCollection: { skill in pendingCollectionAdd = CollectionAddRequest(skills: [skill]) },
				onRemove: usesUIStateMatrixFixture ? nil : { skill in
					if skillDeletionNeedsPreview(skill) {
						requestSkillDeletion(skill, useTrash: skill.canMoveToTrash)
					} else {
						pendingDetailRemoval = skill
					}
				}
			)
			.alert(
				pendingDetailRemoval?.removalConfirmationTitle ?? "",
				isPresented: Binding(
					get: { pendingDetailRemoval != nil },
					set: { if !$0 { pendingDetailRemoval = nil } }
				),
				presenting: pendingDetailRemoval
			) { skill in
				Button("Cancel", role: .cancel) {}
				Button(skill.canMoveToTrash ? String(localized: "Move to Trash") : skill.removalTitle, role: .destructive) {
					requestSkillDeletion(skill, useTrash: skill.canMoveToTrash)
				}
			} message: { skill in
				Text(skill.removalConfirmationMessage)
			}
		}
	}
}
