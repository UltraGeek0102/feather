//
//  CertificatesInfoView.swift
//  Feather
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews
import Zsign
import IDeviceSwift

// MARK: - View
struct CertificatesInfoView: View {
	@Environment(\.dismiss) var dismiss
	@State var data: Certificate?
	@StateObject private var _appsModel = _CertificateAppsModel()
	
	var cert: CertificatePair
	
	// MARK: Body
	var body: some View {
		NBNavigationView(cert.nickname ?? "", displayMode: .inline) {
			Form {
				Section {} header: {
					Image("Cert")
						.resizable()
						.scaledToFit()
						.frame(width: 107, height: 107)
						.frame(maxWidth: .infinity, alignment: .center)
				}
				
				if let data {
					_infoSection(data: data)
				}
				
				_installedAppsSection()
				
				if let data {
					_entitlementsSection(data: data)
					_miscSection(data: data)
				}
				
				Section {
					Button(.localized("Open in Files"), systemImage: "folder") {
						UIApplication.open(Storage.shared.getUuidDirectory(for: cert)!.toSharedDocumentsURL()!)
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
		.onAppear {
			let decoded = Storage.shared.getProvisionFileDecoded(for: cert)
			data = decoded
			_appsModel.load(cert: cert, data: decoded)
		}
	}
}

// MARK: - Extension: View
extension CertificatesInfoView {
	@ViewBuilder
	private func _infoSection(data: Certificate) -> some View {
		NBSection(.localized("Info")) {
			_info(.localized("Name"), description: data.Name)
			_info(.localized("AppID Name"), description: data.AppIDName)
			_info(.localized("Team Name"), description: data.TeamName)
		}
		
		Section {
			_info(.localized("Expires"), description: data.ExpirationDate.expirationInfo().formatted)
				.foregroundStyle(data.ExpirationDate.expirationInfo().color)
			
			_info(.localized("Revoked"), description: cert.revoked ? "✓" : "✗")
			
			if let ppq = data.PPQCheck {
				_info(.localized("PPQCheck"), description: ppq ? "✓" : "✗")
			}
		}
	}
	
	@ViewBuilder
	private func _installedAppsSection() -> some View {
		NBSection(.localized("Installed Apps")) {
			HStack {
				Text(.localized("Total Installed"))
				Spacer()
				if _appsModel.isLoading {
					ProgressView()
						.controlSize(.small)
				} else {
					Text("\(_appsModel.installedApps.count)")
						.foregroundStyle(.secondary)
				}
			}
			
			if !_appsModel.installedApps.isEmpty {
				LabeledContent(.localized("Feather Storage")) {
					Text(ByteCountFormatter.string(fromByteCount: _appsModel.totalFeatherStorage, countStyle: .file))
				}
				
				ForEach(_appsModel.installedApps) { app in
					let bundleId = app.CFBundleIdentifier ?? ""
					HStack(spacing: 12) {
						if let icon = _appsModel.icons[bundleId] {
							Image(uiImage: icon)
								.resizable()
								.scaledToFit()
								.frame(width: 40, height: 40)
								.clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
						} else if let signed = _appsModel.signedByBundleId[bundleId] {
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
						
						if let bytes = _appsModel.featherSizes[bundleId] {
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
			} else if let error = _appsModel.errorMessage, !_appsModel.isLoading {
				VStack(alignment: .leading, spacing: 6) {
					Text(error)
						.font(.caption)
						.foregroundStyle(.secondary)
					Button(.localized("Retry")) {
						_appsModel.load(cert: cert, data: data)
					}
					.font(.caption)
				}
			}
			
			Button(.localized("Refresh"), systemImage: "arrow.clockwise") {
				_appsModel.load(cert: cert, data: data)
			}
			.disabled(_appsModel.isLoading)
		}
	}
	
	@ViewBuilder
	private func _entitlementsSection(data: Certificate) -> some View {
		if let entitlements = data.Entitlements {
			Section {
				NavigationLink(.localized("View Entitlements")) {
					CertificatesInfoEntitlementView(entitlements: entitlements)
				}
			}
		}
	}
	
	@ViewBuilder
	private func _miscSection(data: Certificate) -> some View {
		NBSection(.localized("Misc")) {
			_disclosure(.localized("Platform"), keys: data.Platform)
			
			if let all = data.ProvisionsAllDevices {
				_info(.localized("Provision All Devices"), description: all.description)
			}
			
			if let devices = data.ProvisionedDevices {
				_disclosure(.localized("Provisioned Devices"), keys: devices)
			}
			
			_disclosure(.localized("Team Identifiers"), keys: data.TeamIdentifier)
			
			if let prefix = data.ApplicationIdentifierPrefix{
				_disclosure(.localized("Identifier Prefix"), keys: prefix)
			}
		}
	}
	
	@ViewBuilder
	private func _info(_ title: String, description: String) -> some View {
		LabeledContent(title) {
			Text(description)
		}
		.copyableText(description)
	}
	
	@ViewBuilder
	private func _disclosure(_ title: String, keys: [String]) -> some View {
		DisclosureGroup(title) {
			ForEach(keys, id: \.self) { key in
				Text(key)
					.foregroundStyle(.secondary)
					.copyableText(key)
			}
		}
	}
}

// MARK: - Live Installed Apps Scanner
@MainActor
private final class _CertificateAppsModel: ObservableObject, InstallationProxyAppsDelegate {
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
	
	func load(cert: CertificatePair, data: Certificate?) {
		isLoading = true
		errorMessage = nil
		
		_teamIds = Set(data?.TeamIdentifier ?? [])
		_teamName = data?.TeamName
		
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
