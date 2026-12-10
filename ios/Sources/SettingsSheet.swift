import SwiftUI

/// 排版设置（完整版）
struct SettingsSheet: View {

    @ObservedObject private var settings = ReaderSettings.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    StepperRow(title: "字号",
                               value: $settings.fontSize,
                               range: 14...34, step: 1,
                               format: { "\(Int($0))" })
                    StepperRow(title: "字距",
                               value: $settings.letterSpacing,
                               range: -2...12, step: 1,
                               format: { String(format: "%.1f", $0 / 10) })
                    StepperRow(title: "行距",
                               value: $settings.lineHeight,
                               range: 12...28, step: 1,
                               format: { String(format: "%.1f", $0 / 10) })
                    StepperRow(title: "段距",
                               value: $settings.paraSpacing,
                               range: 0...20, step: 1,
                               format: { String(format: "%.1f", $0 / 10) })
                    StepperRow(title: "缩进",
                               value: $settings.indent,
                               range: 0...4, step: 1,
                               format: { "\(Int($0)) 字" })
                    StepperRow(title: "边距",
                               value: $settings.padding,
                               range: 6...48, step: 2,
                               format: { "\(Int($0))" })
                } header: {
                    Text("正文")
                }

                Section("样式") {
                    Picker("对齐", selection: $settings.align) {
                        ForEach(ReaderSettings.Align.allCases, id: \.self) { a in
                            Text(a.label).tag(a)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("字体", selection: $settings.font) {
                        ForEach(ReaderSettings.FontChoice.allCases, id: \.self) { f in
                            Text(f.label).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("背景") {
                    HStack(spacing: 14) {
                        ForEach(ReaderSettings.Theme.allCases, id: \.self) { t in
                            ThemeSwatch(theme: t, selected: settings.theme == t) {
                                settings.theme = t
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("页眉页脚") {
                    Toggle("显示页眉", isOn: $settings.headerOn)
                    Toggle("显示页脚", isOn: $settings.footerOn)
                }
            }
            .navigationTitle("界面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 带 − / 滑块 / + 的行

struct StepperRow: View {

    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 15))
                Spacer()
                Text(format(value))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    value = max(range.lowerBound, value - step)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Slider(value: $value, in: range, step: step)
                    .tint(Color(red: 0.85, green: 0.36, blue: 0.28))

                Button {
                    value = min(range.upperBound, value + step)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 主题色块

struct ThemeSwatch: View {

    let theme: ReaderSettings.Theme
    let selected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Circle()
                .fill(theme.background)
                .frame(width: 38, height: 38)
                .overlay {
                    Circle().strokeBorder(Color(.separator), lineWidth: 1)
                }
                .overlay {
                    if selected {
                        Circle().strokeBorder(Color(red: 0.85, green: 0.36, blue: 0.28), lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}
