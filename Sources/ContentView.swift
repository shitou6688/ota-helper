//
//  ContentView.swift
//  iOS 14 兼容版本 —— 不使用 borderedProminent / tint / GroupBox 等 iOS 15+ API
//

import SwiftUI

struct StepRow: Identifiable {
    let id = UUID()
    var name: String
    var ok: Bool
    var detail: String
}

// iOS 14 兼容的按钮样式
struct OTAButtonStyle: ButtonStyle {
    var bg: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(bg.opacity(configuration.isPressed ? 0.7 : 1.0))
            .cornerRadius(8)
    }
}

struct ContentView: View {
    @State private var orgName: String = "Supervised Device"
    @State private var channel: Int = 0
    @State private var steps: [StepRow] = []
    @State private var logLines: [String] = []
    @State private var diagText: String = ""
    @State private var busy = false

    private let channelKeys = ["release", "beta", "developer"]
    private let channelNames = ["正式版", "公测版", "开发版"]

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {

                    // ---------- 设备信息 ----------
                    card(title: "设备信息") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("系统: iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
                                .font(.system(size: 12, design: .monospaced))
                            Text("SkipSetup 项数: \(OTAConfig.skipList().count)  (iOS≤14 用保守版)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }

                    // ---------- 参数 ----------
                    card(title: "参数") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("组织名").font(.system(size: 12))
                                TextField("组织名", text: $orgName)
                                    .textFieldStyle(RoundedBorderTextFieldStyle())
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                            }
                            Picker("通道", selection: $channel) {
                                ForEach(0..<channelKeys.count, id: \.self) { i in
                                    Text(channelNames[i]).tag(i)
                                }
                            }
                            .pickerStyle(SegmentedPickerStyle())
                        }
                    }

                    // ---------- 操作 ----------
                    card(title: "操作") {
                        VStack(spacing: 9) {
                            Button("① 开启监管") { runSupervision(true) }
                                .buttonStyle(OTAButtonStyle(bg: Color(red: 0.05, green: 0.39, blue: 0.61)))
                                .disabled(busy)

                            Button("④ 抹除监管") { runSupervision(false) }
                                .buttonStyle(OTAButtonStyle(bg: Color(red: 0.48, green: 0.24, blue: 0.0)))
                                .disabled(busy)

                            Button("③ 写入通道值") { runChannel() }
                                .buttonStyle(OTAButtonStyle(bg: Color(red: 0.05, green: 0.39, blue: 0.61)))
                                .disabled(busy)

                            Button("诊断目录权限") { runDiagnose() }
                                .buttonStyle(OTAButtonStyle(bg: Color.gray))
                                .disabled(busy)
                        }
                    }

                    // ---------- 诊断 ----------
                    if !diagText.isEmpty {
                        card(title: "目录权限诊断") {
                            Text(diagText)
                                .font(.system(size: 10, design: .monospaced))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // ---------- 结果 ----------
                    if !steps.isEmpty {
                        card(title: "执行结果") {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(steps) { s in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(s.ok ? "✓" : "✗")
                                            .foregroundColor(s.ok ? .green : .red)
                                            .font(.system(size: 13, weight: .bold))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(s.name).font(.system(size: 12, weight: .semibold))
                                            Text(s.detail)
                                                .font(.system(size: 10))
                                                .foregroundColor(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ---------- 日志 ----------
                    if !logLines.isEmpty {
                        card(title: "日志") {
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(logLines.indices, id: \.self) { i in
                                    Text(logLines[i])
                                        .font(.system(size: 10, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }

                    if busy {
                        HStack {
                            Spacer()
                            Text("处理中...").font(.system(size: 12)).foregroundColor(.orange)
                            Spacer()
                        }
                    }
                }
                .padding(14)
            }
            .navigationBarTitle("OTA 监管助手", displayMode: .inline)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // MARK: - 卡片容器（iOS 14 兼容）
    @ViewBuilder
    private func card<Content: View>(title: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.blue)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(10)
    }

    // MARK: - Actions
    private func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        logLines.append("\(f.string(from: Date()))  \(s)")
    }

    private func runSupervision(_ on: Bool) {
        busy = true
        steps = []
        log("==== \(on ? "开启" : "抹除")监管 ====")
        let org = orgName.isEmpty ? "Supervised Device" : orgName

        DispatchQueue.global(qos: .userInitiated).async {
            let r = OTAConfig.applySupervision(supervised: on, org: org)
            DispatchQueue.main.async {
                steps = r.map { StepRow(name: $0.name, ok: $0.ok, detail: $0.detail) }
                for s in r {
                    log("\(s.ok ? "[OK]" : "[FAIL]") \(s.name): \(s.detail)")
                }
                let bad = r.filter { !$0.ok }
                if bad.isEmpty {
                    log("完成。请重启设备使配置生效。")
                } else {
                    log("有 \(bad.count) 项失败，请看上方原因。")
                }
                busy = false
            }
        }
    }

    private func runChannel() {
        busy = true
        steps = []
        let key = channelKeys[channel]
        log("==== 写入通道: \(key) ====")

        DispatchQueue.global(qos: .userInitiated).async {
            let r = OTAConfig.applyChannel(key)
            DispatchQueue.main.async {
                steps = r.map { StepRow(name: $0.name, ok: $0.ok, detail: $0.detail) }
                for s in r {
                    log("\(s.ok ? "[OK]" : "[FAIL]") \(s.name): \(s.detail)")
                }
                log("完成。重启后到 设置→通用→软件更新 查看。")
                busy = false
            }
        }
    }

    private func runDiagnose() {
        busy = true
        log("==== 诊断目录权限 ====")
        DispatchQueue.global(qos: .userInitiated).async {
            let d = OTAConfig.diagnose()
            DispatchQueue.main.async {
                diagText = d
                log("诊断完成，请看上方输出。")
                busy = false
            }
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
