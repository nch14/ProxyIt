import SwiftUI

struct AboutView: View {
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: AppIdentity.icon)
                .resizable().interpolation(.high).frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(AppIdentity.name).font(.system(size: 26, weight: .bold, design: .rounded)).padding(.top, 8)
            Text(AppIdentity.versionDescription).font(.callout).foregroundStyle(.secondary).padding(.top, 4)
                .textSelection(.enabled)
            Text(AppIdentity.summary).font(.callout).padding(.top, 14)
            HStack(spacing: 12) {
                Link("项目主页", destination: AppIdentity.projectURL)
                Link("反馈问题", destination: AppIdentity.issuesURL)
            }.buttonStyle(.bordered).padding(.top, 18)
            Text("独立项目，与 OpenAI、Google 无隶属关系。")
                .font(.caption).foregroundStyle(.secondary).padding(.top, 20)
            Text(AppIdentity.copyright).font(.caption).foregroundStyle(.secondary).padding(.top, 6)
        }
        .padding(28)
        .frame(width: 340)
    }
}
