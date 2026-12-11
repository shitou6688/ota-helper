//
//  OTAConfig.swift
//  OTA监管助手
//
//  写入策略（针对 iOS 14 优化）:
//   - preferences 类文件 → CFPreferences API（TrollStore 环境下最可靠）
//   - CloudConfigurationDetails → 直接文件写 + 详细 errno 回报
//   - 全程可诊断，失败不猜原因
//

import Foundation
import CoreFoundation
import Darwin

enum WriteOutcome {
    case ok(String)
    case failed(String)
}

struct StepResult {
    var name: String
    var ok: Bool
    var detail: String
}

struct OTAConfig {

    // MARK: - 路径
    static let cloudDir  = "/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles"
    static let cloudPath = cloudDir + "/CloudConfigurationDetails.plist"

    // MARK: - SkipSetup 列表
    static let skipFull: [String] = [
        "WiFi", "Location", "Restore", "SIMSetup", "Android", "AppleID", "IntendedUser", "TOS",
        "Siri", "ScreenTime", "Diagnostics", "SoftwareUpdate", "Passcode", "Biometric", "Payment",
        "Zoom", "DisplayTone", "MessagingActivationUsingPhoneNumber", "HomeButtonSensitivity",
        "CloudStorage", "ScreenSaver", "TapToSetup", "Keyboard", "PreferredLanguage", "SpokenLanguage",
        "WatchMigration", "OnBoarding", "TVProviderSignIn", "TVHomeScreenSync", "Privacy", "TVRoom",
        "iMessageAndFaceTime", "AppStore", "Safety", "Multitasking", "ActionButton", "TermsOfAddress",
        "AccessibilityAppearance", "Welcome", "Appearance", "RestoreCompleted", "UpdateCompleted",
    ]

    static let skipIOS14: [String] = [
        "WiFi", "Location", "Restore", "SIMSetup", "Android", "AppleID", "TOS",
        "Siri", "ScreenTime", "Diagnostics", "SoftwareUpdate", "Passcode", "Biometric",
        "Payment", "Zoom", "DisplayTone", "MessagingActivationUsingPhoneNumber",
        "HomeButtonSensitivity", "CloudStorage", "ScreenSaver", "Keyboard",
        "PreferredLanguage", "SpokenLanguage", "WatchMigration", "OnBoarding",
        "TVProviderSignIn", "TVHomeScreenSync", "Privacy", "TVRoom",
        "iMessageAndFaceTime", "AppStore", "Multitasking",
        "AccessibilityAppearance", "Welcome", "Appearance",
        "RestoreCompleted", "UpdateCompleted",
    ]

    static var iosMajor: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }

    static func skipList() -> [String] {
        iosMajor <= 14 ? skipIOS14 : skipFull
    }

    // MARK: - 监管 plist 内容
    static func cloudDict(supervised: Bool, org: String) -> [String: Any] {
        [
            "SkipSetup": skipList(),
            "CloudConfigurationUIComplete": true,
            "IsSupervised": supervised,
            "OrganizationName": org,
        ]
    }

    // MARK: - 方式 A: CFPreferences（preferences 域专用）
    /// domain 例如 "com.apple.purplebuddy"
    static func prefsWrite(domain: String, values: [String: Any]) -> WriteOutcome {
        let appID = domain as CFString
        for (k, v) in values {
            CFPreferencesSetValue(k as CFString, v as CFPropertyList, appID,
                                  kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
            CFPreferencesSetValue(k as CFString, v as CFPropertyList, appID,
                                  kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        let ok = CFPreferencesSynchronize(appID, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
        let ok2 = CFPreferencesSynchronize(appID, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        if ok || ok2 {
            return .ok("CFPreferences 写入成功 (\(domain))")
        }
        return .failed("CFPreferences 写入失败 (\(domain))，可能无权限")
    }

    // MARK: - 方式 B: 直接写文件
    static func fileWrite(path: String, dict: [String: Any]) -> WriteOutcome {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: dict, format: .xml, options: 0) else {
            return .failed("plist 序列化失败")
        }

        // 检查目录权限
        let dir = (path as NSString).deletingLastPathComponent
        var isDir: ObjCBool = false
        let dirExists = FileManager.default.fileExists(atPath: dir, isDirectory: &isDir)
        let dirWritable = FileManager.default.isWritableFile(atPath: dir)

        if !dirExists {
            return .failed("目录不存在: \(dir)")
        }
        if !dirWritable {
            return .failed("目录不可写: \(dir)\n(这是 iOS 14 上最常见的失败原因)")
        }

        // 尝试原子写
        let url = URL(fileURLWithPath: path)
        do {
            try data.write(to: url, options: .atomic)
            return .ok("文件写入成功")
        } catch let e as NSError {
            // 退回非原子写
            do {
                try data.write(to: url, options: [])
                return .ok("文件写入成功(非原子)")
            } catch {
                return .failed("写入失败: \(e.localizedDescription) [errno \(e.code)]")
            }
        }
    }

    static func fileRead(path: String) -> [String: Any]? {
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(
            from: d, options: [], format: nil)) as? [String: Any]
    }

    // MARK: - 主流程
    static func applySupervision(supervised: Bool, org: String) -> [StepResult] {
        var out: [StepResult] = []

        // 1. purplebuddy —— 双通道写，确保跳过设置向导
        let buddy: [String: Any] = [
            "SetupDone": true,
            "SetupFinishedAllSteps": true,
            "UserChoseLanguage": true,
        ]
        let buddyPrefs = prefsWrite(domain: "com.apple.purplebuddy", values: buddy)
        if case .ok(let m) = buddyPrefs {
            out.append(.init(name: "purplebuddy(CFPrefs)", ok: true, detail: m))
        } else {
            // 退回文件写
            let p = "/var/mobile/Library/Preferences/com.apple.purplebuddy.plist"
            let r = fileWrite(path: p, dict: buddy)
            switch r {
            case .ok(let m): out.append(.init(name: "purplebuddy(文件)", ok: true, detail: m))
            case .failed(let m): out.append(.init(name: "purplebuddy", ok: false, detail: m))
            }
        }

        // 2. 监管配置 —— 只能直接写文件
        let dict = cloudDict(supervised: supervised, org: org)
        let r = fileWrite(path: cloudPath, dict: dict)
        switch r {
        case .ok(let m):
            // 读回验证
            if let back = fileRead(path: cloudPath),
               let v = back["IsSupervised"] as? Bool, v == supervised {
                let n = (back["SkipSetup"] as? [String])?.count ?? 0
                out.append(.init(name: "监管配置", ok: true,
                                 detail: "\(m)，已验证 IsSupervised=\(supervised)，SkipSetup=\(n)项"))
            } else {
                out.append(.init(name: "监管配置", ok: false,
                                 detail: "\(m)，但读回校验不一致"))
            }
        case .failed(let m):
            out.append(.init(name: "监管配置", ok: false, detail: m))
        }

        return out
    }

    static func applyChannel(_ key: String) -> [StepResult] {
        var d: [String: Any] = [
            "MobileAssetSUAllowOSVersionChange": true,
            "MobileAssetSUAllowSameVersionFullReplacement": true,
        ]
        if key == "beta" {
            d["MobileAssetServerURL"] = "https://mesu.apple.com/assets/beta/"
        } else if key == "developer" {
            d["MobileAssetServerURL"] = "https://mesu.apple.com/assets/developer/"
        }

        let prefs = prefsWrite(domain: "com.apple.MobileAsset", values: d)
        switch prefs {
        case .ok(let m):
            return [.init(name: "OTA 通道(CFPrefs)", ok: true, detail: "\(m) 通道=\(key)")]
        case .failed:
            let p = "/var/mobile/Library/Preferences/com.apple.MobileAsset.plist"
            let r = fileWrite(path: p, dict: d)
            switch r {
            case .ok(let m): return [.init(name: "OTA 通道(文件)", ok: true, detail: m)]
            case .failed(let m): return [.init(name: "OTA 通道", ok: false, detail: m)]
            }
        }
    }

    // MARK: - 诊断
    static func diagnose() -> String {
        var L: [String] = []
        L.append("=== 环境 ===")
        L.append("iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        L.append("uid=\(getuid())  euid=\(geteuid())  gid=\(getgid())")
        L.append("SkipSetup 项数: \(skipList().count)")
        L.append("")

        L.append("=== 目录权限 ===")
        let dirs: [(String, String)] = [
            ("监管配置目录", cloudDir),
            ("监管配置文件", cloudPath),
            ("purplebuddy", "/var/mobile/Library/Preferences/com.apple.purplebuddy.plist"),
            ("MobileAsset", "/var/mobile/Library/Preferences/com.apple.MobileAsset.plist"),
            ("Preferences根", "/var/mobile/Library/Preferences"),
        ]
        for (name, p) in dirs {
            let dir = (p as NSString).deletingLastPathComponent
            var isDir: ObjCBool = false
            let e = FileManager.default.fileExists(atPath: dir, isDirectory: &isDir)
            let w = FileManager.default.isWritableFile(atPath: dir)
            let fe = FileManager.default.fileExists(atPath: p)
            var attr = ""
            if let a = try? FileManager.default.attributesOfItem(atPath: dir) {
                let owner = (a[.ownerAccountName] as? String) ?? "?"
                let perm = (a[.posixPermissions] as? NSNumber)?.intValue ?? 0
                attr = String(format: "owner=%@ perm=%o", owner, perm)
            }
            L.append("\(name)")
            L.append("  目录存在=\(e)  可写=\(w)  文件存在=\(fe)  \(attr)")
        }
        L.append("")

        L.append("=== 结论 ===")
        if FileManager.default.isWritableFile(atPath: cloudDir) {
            L.append("监管目录可写 → 直接写入方案可行")
        } else {
            L.append("监管目录不可写 → 直接写入会失败")
            L.append("建议改用：电脑端备份恢复方案")
        }
        return L.joined(separator: "\n")
    }
}
