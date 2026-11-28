import AppKit
import SwiftUI
import ProxyItCore

struct ConfigurationView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: AppIdentity.icon)
                    .resizable().interpolation(.high).frame(width: 48, height: 48).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(AppIdentity.name).font(.title3.bold())
                        Text(AppIdentity.version).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(AppIdentity.tagline).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if model.dirty {
                    Text("未保存")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.orange.opacity(0.12), in: Capsule())
                }
            }.padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            if let error = model.loadError {
                VStack(alignment: .leading, spacing: 10) {
                    Text(error).foregroundStyle(.red)
                    HStack {
                        Button("显示配置文件") { model.revealConfigFile() }
                        Button("重新载入") { model.reload() }
                    }
                }.padding()
            }
            TabView {
                profiles.tabItem { Label("Profiles", systemImage: "slider.horizontal.3") }
                applications.tabItem { Label("应用", systemImage: "app.dashed") }
            }.padding(16).disabled(model.loadError != nil || model.busy)
            Divider()
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                if let status = model.statusMessage {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("还原") { model.revert() }.disabled(!model.dirty || model.busy)
                Button("保存") { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.dirty || model.busy || model.loadError != nil)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
    }

    private var profiles: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $model.editingID) {
                    ForEach(model.draft.profiles) { profile in
                        HStack {
                            Image(systemName: "network").foregroundStyle(.secondary)
                            Text(profile.name)
                            Spacer()
                            if model.draft.selectedProfileID == profile.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).help("默认 Profile")
                            }
                        }.tag(profile.id)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                Divider()
                HStack(spacing: 2) {
                    Button { model.addProfile() } label: {
                        Image(systemName: "plus").frame(width: 24, height: 22)
                    }.help("新建 Profile")
                    Button { model.addProfile(copy: true) } label: {
                        Image(systemName: "doc.on.doc").frame(width: 24, height: 22)
                    }.help("复制 Profile")
                    Button { model.removeProfile() } label: {
                        Image(systemName: "minus").frame(width: 24, height: 22)
                    }
                    .disabled(model.draft.profiles.count <= 1 || model.editingID == nil).help("删除 Profile")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }.frame(width: 210)
            Divider()
            if let profile = model.draft.profiles.first(where: { $0.id == model.editingID }) {
                ProfileEditor(profile: Binding(
                    get: { model.draft.profiles.first { $0.id == profile.id } ?? profile },
                    set: { updated in
                        if let index = model.draft.profiles.firstIndex(where: { $0.id == profile.id }) { model.draft.profiles[index] = updated }
                    }
                ), isDefault: model.draft.selectedProfileID == profile.id) {
                    model.draft.selectedProfileID = profile.id
                }.id(profile.id)
            } else {
                Text("选择或新建一个 Profile").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var applications: some View {
        Form {
            ForEach(TargetApp.allCases) { app in
                Section(app.name) {
                    Picker("默认 Profile", selection: profileBinding(for: app)) {
                        Text("跟随默认（\(model.draft.selectedProfile?.name ?? "未选择")）").tag(UUID?.none)
                        ForEach(model.draft.profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }
                    HStack {
                        TextField("路径", text: pathBinding(for: app), prompt: Text("自动查找 \(app.name).app"))
                        Button("选择…") { model.chooseApp(app) }
                    }
                    Text(discoveryStatus(for: app))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Section("终端") {
                Picker("默认 Profile", selection: $model.draft.terminalProfileID) {
                    Text("跟随默认（\(model.draft.selectedProfile?.name ?? "未选择")）").tag(UUID?.none)
                    ForEach(model.draft.profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
                Text("每次点击打开新的系统终端窗口并预置代理环境变量。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("配置文件") {
                Button("在访达中显示 config.json") { model.revealConfigFile() }
                Text(model.store.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }.formStyle(.grouped)
    }

    private func profileBinding(for app: TargetApp) -> Binding<UUID?> {
        Binding(
            get: { model.draft.profileID(for: app) },
            set: { model.draft.setProfileID($0, for: app) }
        )
    }

    private func pathBinding(for app: TargetApp) -> Binding<String> {
        app == .chatgpt ? $model.draft.chatgptPath : $model.draft.antigravityPath
    }

    private func discoveryStatus(for app: TargetApp) -> String {
        do {
            let url = try AppInstallation.url(for: app, configuredPath: model.draft.path(for: app))
            return "已找到：\(url.path)"
        } catch {
            return "未找到应用"
        }
    }
}

private struct ProfileEditor: View {
    @Binding var profile: Profile
    let isDefault: Bool
    let makeDefault: () -> Void

    var body: some View {
        Form {
            Section("Profile") {
                TextField("名称", text: $profile.name)
                HStack {
                    Text(isDefault ? "当前默认 Profile" : "非默认 Profile").foregroundStyle(.secondary)
                    Spacer()
                    if !isDefault { Button("设为默认", action: makeDefault) }
                }
            }
            Section {
                TextField("HTTP", text: $profile.http, prompt: Text("http://127.0.0.1:7890"))
                TextField("HTTPS", text: $profile.https, prompt: Text("留空则使用 HTTP"))
                TextField("SOCKS5", text: $profile.socks, prompt: Text("socks5://127.0.0.1:1080"))
            } header: {
                sectionHeader("代理服务器", subtitle: "至少填写一个，需含协议与端口（暂不支持账密）")
            }
            Section {
                TextField("绕过代理", text: $profile.bypass, prompt: Text("localhost,127.0.0.1,::1"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(2...4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } header: {
                sectionHeader("绕过代理", subtitle: "逗号分隔，支持域名、IP 或 CIDR（如 .company.com）")
            }
        }.formStyle(.grouped)
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(subtitle)
                .font(.caption)
                .fontWeight(.regular)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}
