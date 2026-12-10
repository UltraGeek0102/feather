//
//  TabEnum.swift
//  feather
//
//  Created by samara on 22.03.2025.
//

import SwiftUI
import CoreData
import NimbleViews
import IDeviceSwift
import Zsign

enum TabEnum: String, CaseIterable, Hashable {
	case sources
	case library
	case installed
	case settings
	case certificates
	
	var title: String {
		switch self {
		case .sources: 		return .localized("Sources")
		case .library: 		return .localized("Library")
		case .installed: 	return .localized("Installed")
		case .settings: 	return .localized("Settings")
		case .certificates: return .localized("Certificates")
		}
	}
	
	var icon: String {
		switch self {
		case .sources: 		return "globe.desk"
		case .library: 		return "square.grid.2x2"
		case .installed: 	return "apps.iphone"
		case .settings: 	return "gearshape.2"
		case .certificates: return "person.text.rectangle"
		}
	}
	
	@ViewBuilder
	static func view(for tab: TabEnum) -> some View {
		switch tab {
		case .sources: SourcesView()
		case .library: LibraryView()
		case .installed: InstalledAppsTabView()
		case .settings: SettingsView()
		case .certificates: NBNavigationView(.localized("Certificates")) { CertificatesView() }
		}
	}
	
	static var defaultTabs: [TabEnum] {
		return [
			.sources,
			.library,
			.installed,
			.settings
		]
	}
	
	static var customizableTabs: [TabEnum] {
		return [
			.certificates
		]
	}
}

// MARK: - Installed Apps Tab
private struct InstalledAppsTabView: View {
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>
	
	@StateObject private var _model = _InstalledTabModel()
	@State private var _selectedCertId: NSManagedObjectID?
	
	private var _activeCert: CertificatePair? {
		if let id = _selectedCertId,
		   let match = _certificates.first(where: { $0.objectID == id }) {
			return match
		}
		return _certificates.first(where: { $0.isDefault }) ?? _certificates.first
	}
	
	var body: some View {
		NBNavigationView(.localized("Installed")) {
			List {
				if _certificates.count > 1, let active = _activeCert {
					Section {
						Picker(.localized("Certificate"), selection: Binding(
							get: { active.objectID },
							set: { newId in
								_selectedCertId = newId
								if let cert = _certificates.first(where: { $0.objectID == newId }) {
									_model.load(cert: cert)
								}
							}
						)) {
							ForEach(_certificates, id: \.objectID) { cert in
								let decoded = Storage.shared.getProvisionFileDecoded(for: cert)
								Text(cert.nickname ?? decoded?.Name ?? .localized("Unknown"))
									.tag(cert.objectID)
							}
						}
					}
				}
				
				Section {
					HStack {
						Text(.localized("Total Installed"))
						Spacer()
						if _model.isLoading {
							ProgressView()
								.controlSize(.small)
						} else {
							Text("\(_model.installedApps.count)")
								.foregroundStyle(.secondary)
						}
					}
					
					if !_model.installedApps.isEmpty {
						LabeledContent(.localized("Feather Storage")) {
							Text(ByteCountFormatter.string(fromByteCount: _model.totalFeatherStorage, countStyle: .file))
						}
					}
				}
				
				if !_model.installedApps.isEmpty {
					NBSection(.localized("Apps")) {
						ForEach(_model.installedApps) { app in
							let bundleId = app.CFBundleIdentifier ?? ""
							HStack(spacing: 12) {
								if let icon = _model.icons[bundleId] {
									Image(uiImage: icon)
										.resizable()
										.scaledToFit()
										.frame(width: 40, height: 40)
										.clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
								} else if let signed = _model.signedByBundleId[bundleId] {
									FRAppIconView(app: signed, size: 40)
								} else {
									RoundedRectangle(cornerRadius: 9, style: .continuous)
										.fill(Color.secondary.opacity(0.2))
										.frame(width: 40, height: 40)
								}
								
								VStack(alignment: .leading, spacing: 2) {
									Text(app.CFBundleDisplayName ?? app.CFBundleName ?? bundleId)
										.font(.body)
										.lineLimit(1)
									
									Text(bundleId)
										.font(.caption)
										.foregroundStyle(.secondary)
										.lineLimit(1)
								}
								
								Spacer()
								
								if let bytes = _model.featherSizes[bundleId] {
									Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
										.font(.subheadline)
										.foregroundStyle(.secondary)
								} else {
									Text(.localized("Not in Feather"))
										.font(.caption)
										.foregroundStyle(.tertiary)
								}
							}
						}
					}
				} else if let error = _model.errorMessage, !_model.isLoading {
					Section {
						VStack(alignment: .leading, spacing: 6) {
							Text(error)
								.font(.caption)
								.foregroundStyle(.secondary)
							Button(.localized("Retry")) {
								_model.load(cert: _activeCert)
							}
							.font(.caption)
						}
					}
				}
			}
			.refreshable {
				_model.load(cert: _activeCert)
			}
			.toolbar {
				NBToolbarButton(
					systemImage: "arrow.clockwise",
					placement: .topBarTrailing
				) {
					_model.load(cert: _activeCert)
				}
			}
		}
		.onAppear {
			_model.load(cert: _activeCert)
		}
	}
}

// MARK: - ViewModel
@MainActor
private final class _InstalledTabModel: ObservableObject, InstallationProxyAppsDelegate {
	@Published var installedApps: [IDeviceSwift.AppInfo] = []
	@Published var isLoading = false
	@Published var errorMessage: String?
	@Published var icons: [String: UIImage] = [:]
	@Published var featherSizes: [String: Int64] = [:]
	
	var signedByBundleId: [String: Signed] = [:]
	private var _teamIds: Set<String> = []
	private var _teamName: String?
	private var _proxy: InstallationAppProxy?
	
	var totalFeatherStorage: Int64 {
		installedApps.reduce(0) { sum, app in
			guard let bundleId = app.CFBundleIdentifier else { return sum }
			return sum + (featherSizes[bundleId] ?? 0)
		}
	}
	
	func load(cert: CertificatePair?) {
		guard let cert else {
			installedApps = []
			errorMessage = .localized("No certificate selected.")
			return
		}
		
		isLoading = true
		errorMessage = nil
		
		let decoded = Storage.shared.getProvisionFileDecoded(for: cert)
		_teamIds = Set(decoded?.TeamIdentifier ?? [])
		_teamName = decoded?.TeamName
		
		let signedApps = cert.signedApps as? Set<Signed> ?? []
		var map: [String: Signed] = [:]
		var sizeTargets: [(String, URL)] = []
		for signed in signedApps {
			if let id = signed.identifier {
				map[id] = signed
				if let dir = Storage.shared.getAppDirectory(for: signed) {
					sizeTargets.append((id, dir))
				}
			}
		}
		signedByBundleId = map
		
		Task.detached(priority: .userInitiated) {
			var computed: [String: Int64] = [:]
			for (id, url) in sizeTargets {
				computed[id] = Self._directorySize(at: url)
			}
			await MainActor.run {
				self.featherSizes = computed
			}
		}
		HeartbeatManager.shared.isRestartInProgress = false
		let proxy = InstallationAppProxy()
		proxy.delegate = self
		_proxy = proxy
		
		Task {
			do {
				try await proxy.listApps()
			} catch {
				await MainActor.run {
					self.isLoading = false
					self.errorMessage = error.localizedDescription
				}
			}
		}
	}
	
	nonisolated func updateApplications(with apps: [IDeviceSwift.AppInfo]) {
		Task { @MainActor in
			let filtered = apps.filter { app in
				guard app.ApplicationType == "User" else { return false }
				let signer = app.SignerIdentity ?? ""
				let isBeta = app.Entitlements?["beta-reports-active"]?.value as? Bool ?? false
				guard !isBeta,
					  signer.caseInsensitiveCompare("Apple iPhone OS Application Signing") != .orderedSame else {
					return false
				}
				
				if let teamId = app.Entitlements?["com.apple.developer.team-identifier"]?.value as? String,
				   _teamIds.contains(teamId) {
					return true
				}
				if let appId = app.Entitlements?["application-identifier"]?.value as? String,
				   _teamIds.contains(where: { appId.hasPrefix("\($0).") }) {
					return true
				}
				if let teamName = _teamName, !teamName.isEmpty,
				   signer.localizedCaseInsensitiveContains(teamName) {
					return true
				}
				if let bundleId = app.CFBundleIdentifier, signedByBundleId[bundleId] != nil {
					return true
				}
				return false
			}
			.sorted {
				let lhs = $0.CFBundleDisplayName ?? $0.CFBundleName ?? $0.CFBundleIdentifier ?? ""
				let rhs = $1.CFBundleDisplayName ?? $1.CFBundleName ?? $1.CFBundleIdentifier ?? ""
				return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
			}
			
			installedApps = filtered
			isLoading = false
			
			for app in filtered {
				guard let bundleId = app.CFBundleIdentifier, icons[bundleId] == nil else { continue }
				Task {
					if let image = try? await InstallationAppProxy.getAppIconCached(for: bundleId) {
						await MainActor.run {
							self.icons[bundleId] = image
						}
					}
				}
			}
		}
	}
	
	nonisolated private static func _directorySize(at url: URL) -> Int64 {
		let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
		guard let enumerator = FileManager.default.enumerator(
			at: url,
			includingPropertiesForKeys: Array(keys),
			options: []
		) else {
			return 0
		}
		
		var total: Int64 = 0
		for case let fileURL as URL in enumerator {
			guard let values = try? fileURL.resourceValues(forKeys: keys),
				  values.isRegularFile == true else {
				continue
			}
			total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
		}
		return total
	}
}
