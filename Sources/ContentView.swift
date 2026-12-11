//
//  ContentView.swift
//

import SwiftUI

struct Step: Identifiable {
    let id = UUID()
    var name: String
    var ok: Bool
    var detail: String
}

struct ContentView: View {
    @State private var orgName: String = "Supervised Device"
    @State private var channel: String = "release"
    @State private var logs: [String] = []
    @State private var steps: [Step] = []
    @State private var diag: String = ""
    @State private var busy = false
    @State private var showAlert = false
    @State private var alertTitle = ""
    @State private var alertMsg = ""

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {

                    // 设备信息
                    GroupBox(label: Label("设备信息", systemImage: "iphone")) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("系统: iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
                                .font(.system(.caption, design: .monospaced))
                            Text("SkipSetup 项数: \(OTAConfig.skipSetupList().count)  (≤14 用保守版)")
                                .font(.system(.caption, design: .monospaced))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }

                    // 操作区
                    GroupBox(label: Label("操作", systemImage: "wrench.and.screwdriver")) {
                        VStack(spacing: 10) {
                            HStack {
                                Text("组织名").font(.caption)
                                TextField("组织名", text: $orgName)
                                    .textFieldStyle(.roundedBorder)
                                    .autocapitalization(.none)
                            }

                            HStack {
                                Text("通道").font(.caption)
                                Picker("", selection: $channel) {
                                    Text("正式版").tag("release")
                                    Text("公测版").tag("beta")
                                    Text("开发版").tag("developer")
                                }
                                .pickerStyle(.segmented)
                            }

                            Button(action: { runSupervision(true) }) {
                                Label("开启监管", systemImage: "lock.shield")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(busy)

                            Button(action: { runSupervision(false) }) {
                                Label("抹除监管", systemImage: "lock.open")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            .disabled(busy)

                            Button(action: { runChannel() }) {
                                Label("写入通道值", systemImage: "antenna.radiowaves.left.and.right")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(busy)

                            Button(action: { runDiagnose() }) {
                                Label("诊断目录权限", systemImage: "stethoscope")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.gray)
                            .disabled(busy)
                        }
                        .padding(.vertical, 4)
                    }

                    // 结果
                    if !steps.isEmpty {
                        GroupBox(label: Label("执行结果", systemImage: "checkmark.circle")) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(steps) { s in
                                    HStack(alignment: .top) {
                                        Image(systemName: s.ok ? "checkmark.circle.fill"
                                                              : "xmark.circle.fill")
                                            .foregroundColor(s.ok ? .green : .red)
                                        VStack(alignment: .leading) {
                                            Text(s.name).font(.caption).bold()
                                            Text(s.detail).font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                        }
                    }

                    // 诊断输出
                    if !diag.isEmpty {
                        GroupBox(label: Label("目录权限诊断", systemImage: "folder.badge.questionmark")) {
                            Text(diag)
                                .font(.system(.caption2, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                        }
                    }

                    // 日志
                    GroupBox(label: Label("日志", systemImage: "text.alignleft")) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(logs.indices, id: \.self) { i in
                                Text(logs[i])
                                    .font(.system(.caption2, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding()
            }
            .navigationTitle("OTA 监管助手")
            .alert(isPresented: $showAlert) {
                Alert(title: Text(alertTitle), message: Text(alertMsg),
                      dismissButton: .default(Text("好")))
            }
        }
    }

    // MARK: - Actions

    private func log(_ s: String) {
        logs.append(s)
    }

    private func runSupervision(_ enabled: Bool) {
        busy = true
        log("==== \(enabled ? "开启" : "抹除")监管 ====")
        let org = orgName.isEmpty ? "Supervised Device" : orgName

        DispatchQueue.global(qos: .userInitiated).async {
            let r = OTAConfig.applySupervision(enabled: enabled, org: org)
            DispatchQueue.main.async {
                steps = r.map { Step(name: $0.name, ok: $0.ok, detail: $0.detail) }
                for s in r {
                    log("\(s.ok ? "[OK]" : "[FAIL]") \(s.name): \(s.detail)")
                }
                let failed = r.filter { !$0.ok }
                if failed.isEmpty {
                    log("完成。请重启设备使配置生效。")
                    alertTitle = "写入成功"
                    alertMsg = "已写入配置文件。\n\n请手动重启设备，或使用巨魔的重启功能。"
                } else {
                    log("有 \(failed.count) 项失败。")
                    alertTitle = "部分失败"
                    alertMsg = failed.map { "\($0.name): \($0.detail)" }
                        .joined(separator: "\n\n")
                    showAlert = true
                }
                busy = false
            }
        }
    }

    private func runChannel() {
        busy = true
        log("==== 写入通道: \(channel) ====")
        DispatchQueue.global(qos: .userInitiated).async {
            let r = OTAConfig.applyChannel(channel)
            DispatchQueue.main.async {
                steps = r.map { Step(name: $0.name, ok: $0.ok, detail: $0.detail) }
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
        DispatchQueue.global(qos: .userInitiated).async {
            let d = OTAConfig.diagnose()
            DispatchQueue.main.async {
                diag = d
                log("诊断完成")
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
