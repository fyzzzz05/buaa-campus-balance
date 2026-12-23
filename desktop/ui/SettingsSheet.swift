import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focusedField: Field?

    @State private var lighting: String = ""
    @State private var air: String = ""
    @State private var dorm: String = ""
    @State private var showExtra: Bool = false

    private enum Field: Hashable {
        case lighting, air, dorm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("设置电表号")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(CampusTheme.ink(scheme))

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(CampusTheme.accent(scheme))
                    .padding(.top, 1)
                Text("不知道电表号？请从北航总务公众号查询自己的电表号。")
                    .font(.system(size: 13))
                    .foregroundStyle(CampusTheme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(CampusTheme.side(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(CampusTheme.line(scheme), lineWidth: 1)
            )

            fieldRow(title: "照明电表号", placeholder: "请输入照明电表号", text: $lighting, field: .lighting)
            fieldRow(title: "空调电表号", placeholder: "请输入空调电表号", text: $air, field: .air)

            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showExtra.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showExtra ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text("其他设置")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(CampusTheme.muted(scheme))
                }
                .buttonStyle(.plain)
                .noFocusOutline()

                if showExtra {
                    fieldRow(title: "宿舍名称", placeholder: "如：沙河 1 号楼", text: $dorm, field: .dorm)
                }
            }

            if !store.settingsError.isEmpty {
                Text(store.settingsError)
                    .font(.system(size: 12))
                    .foregroundStyle(CampusTheme.error(scheme))
            }

            HStack(spacing: 10) {
                Spacer()
                Button("取消") {
                    store.showSettingsSheet = false
                }
                .buttonStyle(PillButtonStyle())
                .noFocusOutline()

                Button(store.savingSettings ? "保存中…" : "保存") {
                    let draft = DormSettings(dorm: dorm, lighting: lighting, air: air)
                    Task { await store.saveSettings(draft) }
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                .noFocusOutline()
                .disabled(store.savingSettings)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 440)
        .background(CampusTheme.panel(scheme))
        .onAppear {
            lighting = store.settings.lighting
            air = store.settings.air
            dorm = store.settings.dorm
            showExtra = !dorm.isEmpty
        }
    }

    private func fieldRow(title: String, placeholder: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(CampusTheme.ink(scheme))
            TextField(placeholder, text: text)
                .focused($focusedField, equals: field)
                .modifier(SoftInputFieldStyle(focused: focusedField == field, cornerRadius: 12, height: 42))
        }
    }
}
