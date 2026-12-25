//  DylixBuildPreferencesView.swift
//  Dylix — default & per-project build settings.
//
//  Ported from Studio.m StudioBuildPreferences (Dylix v1.1.1 Build255, a5564965):
//  - 4 sections: "SDK 与兼容系统" (编译 SDK / 最低系统 / C++ 标准),
//    "构建产物" (动态库 .dylib / Debian 包 .deb / 未签名 IPA .ipa, dylib 与 deb 至少一项),
//    "DEB 类型 · 可多选" (无根 rootless iphoneos-arm64 / 有根 rootful
//    iphoneos-arm / 隐根 roothide iphoneos-arm64e),
//    "自定义产物昵称 / 文件名模板" (deb + dylib patterns, live preview).
//  - Global defaults live in UserDefaults (StudioSDKVersion /
//    StudioDeploymentTarget / StudioCxxStandard); per-project overrides live
//    in MobileCompiler.json. A project row "输出跟随全局" / "包类型跟随全局"
//    clears the override. Effective values come from TMCEffectiveBuildOptions.
//  - SDK choice validates installation (TMCSDKIsInstalled): picking an
//    uninstalled SDK is refused with a prompt to open 安装工具.
//  - Footers verbatim from the original (SDK 26 C++ note, deb/dylib
//    definitions, template placeholders).
//  - Template placeholders: {name} {product} {version} {platform}
//    {packageArch} {scheme} {arch} {date} {time} {package} {author}
//    ({architecture} kept for compatibility). Default deb pattern
//    "{name}_{version}_{architecture}".
//
//  SDK availability check: 与 DylixCore 的 SDK 注册表一致
//  (DylixCore/SDKResources.m 的 TMCSupportedSDKVersions / TMCSDKIsAvailable)：
//  可选版本来自注册表，16.4 随包内嵌，其余按需下载后解压；本视图不再自带
//  版本列表。See the note on `isSDKInstalled`.

import SwiftUI

/// Build settings. `project == nil` edits the global defaults;
/// otherwise it edits that project's MobileCompiler.json overrides.
struct DylixBuildPreferencesView: View {
    let project: DylixProject?

    @State private var sdkVersion = "27.3"
    @State private var deploymentTarget = "15.0"
    @State private var cxxStandard = "gnu++17"
    @State private var exportDylib = true
    @State private var exportDeb = true
    @State private var exportIPA = false
    @State private var schemes: Set<String> = ["rootless"]
    @State private var debPattern = ""
    @State private var dylibPattern = ""
    @State private var inheritOutput = false
    @State private var inheritSchemes = false
    @State private var errorMessage: String?
    @State private var showMissingSDK: String?
    @State private var sdk26Installed = false
    @State private var sdk27Installed = false
    @State private var editingPattern: PatternKind?

    enum PatternKind: Identifiable {
        case deb, dylib
        var id: String { self == .deb ? "deb" : "dylib" }
    }

    private var isGlobal: Bool { project == nil }

    /// 「编译 SDK」可选值，来自 DylixCore 注册表（顺序即注册表顺序）。
    static var supportedSDKVersions: [String] { TMCSupportedSDKVersions() ?? [] }

    /// 由注册表生成的选择提示，避免界面里散落写死的版本号。
    static var sdkChoiceHint: String {
        "可选 iOS " + supportedSDKVersions.joined(separator: " / ") + "；较新版本提供液态玻璃等新 API 声明，未安装时可在“安装工具”下载。"
    }

    private var effective: [String: Any] {
        let defaults = UserDefaults.standard
        var base: [String: Any] = [
            "sdkVersion": defaults.string(forKey: "StudioSDKVersion") ?? "27.3",
            "deploymentTarget": defaults.string(forKey: "StudioDeploymentTarget") ?? "15.0",
            "cxxStandard": defaults.string(forKey: "StudioCxxStandard") ?? "gnu++17",
            "package": defaults.object(forKey: "StudioPackage") as? Bool ?? true,
            "exportDylib": defaults.object(forKey: "StudioExportDylib") as? Bool ?? true,
            "exportIPA": defaults.object(forKey: "StudioExportIPA") as? Bool ?? false,
            "packageSchemes": defaults.stringArray(forKey: "StudioPackageSchemes") ?? ["rootless"],
            "outputPattern-deb": defaults.string(forKey: "StudioOutputPattern-deb") ?? "{name}_{version}_{architecture}",
            "outputPattern-dylib": defaults.string(forKey: "StudioOutputPattern-dylib") ?? "{name}",
        ]
        if let project {
            for (key, value) in DylixProjectStore.manifest(at: project.root) { base[key] = value }
        }
        return base
    }

    var body: some View {
        Form {
            Section {
                sdkRow(title: "编译 SDK", value: sdkVersion) {
                    showSDKPicker(kind: .sdk)
                }
                sdkRow(title: "最低系统", value: deploymentTarget) {
                    showSDKPicker(kind: .deployment)
                }
                sdkRow(title: "C++ 标准", value: cxxStandard) {
                    showSDKPicker(kind: .cxx)
                }
            } header: {
                Text("SDK 与兼容系统")
            } footer: {
                Text("SDK 决定可使用的接口；最低系统版本决定产物运行要求。选择后自动保存。新 API 请用 @available 判断。最低支持 iOS 15.0；SDK 26 的 C++ 使用 Clang 14 兼容标准库头文件。")
            }

            Section {
                if project != nil {
                    Toggle("输出跟随全局", isOn: $inheritOutput)
                        .onChange(of: inheritOutput) { _ in applyOutputInheritance() }
                }
                Toggle("动态库 (.dylib)", isOn: $exportDylib)
                    .onChange(of: exportDylib) { _ in outputChanged() }
                Toggle("Debian 包 (.deb)", isOn: $exportDeb)
                    .onChange(of: exportDeb) { _ in outputChanged() }
                Toggle("未签名 IPA (.ipa)", isOn: $exportIPA)
                    .onChange(of: exportIPA) { _ in save() }
            } header: {
                Text("构建产物")
            } footer: {
                Text("dylib 是可单独导出的动态库；deb 是包含动态库的安装包；ipa 是未签名的应用安装包，需工程内有 main 与 appResources。dylib 与 deb 至少选择一项。")
            }

            Section {
                if project != nil {
                    HStack {
                        Text("包类型跟随全局")
                        Spacer()
                        if inheritSchemes { Image(systemName: "checkmark").foregroundStyle(DylixTheme.accent) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        inheritSchemes = true
                        schemes = Set((effective["packageSchemes"] as? [String]) ?? ["rootless"])
                        save()
                    }
                    .disabled(!exportDeb)
                }
                ForEach(DylixBuildPreferencesView.schemeRows, id: \.id) { row in
                    Toggle(row.label, isOn: Binding(
                        get: { schemes.contains(row.id) },
                        set: { on in
                            inheritSchemes = false
                            if on { schemes.insert(row.id) } else { schemes.remove(row.id) }
                            save()
                        }
                    ))
                    .disabled(!exportDeb)
                }
            } header: {
                Text("DEB 类型 · 可多选")
            } footer: {
                Text("开启 deb 后启用包类型，首次开启默认无根。可同时构建多种包。")
            }

            Section {
                patternRow(kind: .deb, title: "Debian 包 (.deb)", pattern: debPattern)
                patternRow(kind: .dylib, title: "动态库 (.dylib)", pattern: dylibPattern)
            } header: {
                Text("自定义产物昵称 / 文件名模板")
            } footer: {
                Text("留空跟随全局。预览使用本项目元数据和本次打开设置的时间。支持 {name}、{product}、{version}、{platform}（iphoneos）、{packageArch}（arm / arm64 / arm64e）、{scheme}（rootless / rootful / roothide）、{arch}（CPU）、{date}、{time}、{package}、{author}。{architecture} 保留兼容旧模板。自动添加扩展名；DEB 重名时追加编号；独立 dylib 仅导出一个（首个所选包类型）。")
            }
        }
        .navigationTitle(project == nil ? "默认构建设置" : "项目构建设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingPattern) { kind in
            NavigationStack {
                DylixPatternEditor(kind: kind, debPattern: $debPattern, dylibPattern: $dylibPattern) { save() }
            }
        }
        .sheet(item: $pendingPicker, onDismiss: {
            sdk26Installed = isSDKInstalled("26.0")
            sdk27Installed = isSDKInstalled("27.2")
        }) { kind in
            NavigationStack {
                List {
                    Section {
                        ForEach(pickerChoices(for: kind), id: \.label) { choice in
                            if kind == .sdk, let version = choice.value, !isSDKInstalled(version) {
                                NavigationLink {
                                    DylixToolInstallView(sdkOnly: true)
                                        .navigationTitle("iOS 编译 SDK")
                                        .navigationBarTitleDisplayMode(.inline)
                                        .onDisappear {
                                            sdk26Installed = isSDKInstalled("26.0")
                                            sdk27Installed = isSDKInstalled("27.2")
                                        }
                                } label: {
                                    Label("下载 iOS \(version) SDK", systemImage: "arrow.down.circle")
                                }
                                .accessibilityIdentifier("build.sdk\(version == "26.0" ? "26" : "27").download")
                            } else {
                                Button(choice.label) {
                                    pickSDKValue(choice.value, kind: kind)
                                    pendingPicker = nil
                                }
                            }
                        }
                    } header: {
                        Text(kind == .sdk ? "编译 SDK" : kind == .deployment ? "最低系统版本" : "C++ 标准")
                    } footer: {
                        switch kind {
                        case .sdk: Text(Self.sdkChoiceHint)
                        case .deployment: Text("仅改变插件产物的最低运行版本，不修改手机系统。")
                        case .cxx: Text("GNU 方言支持 typeof 等扩展；项目中的显式 Makefile -std 设置优先导入。")
                        }
                    }
                }
                .onAppear {
                    if kind == .sdk {
                        sdk26Installed = isSDKInstalled("26.0")
                        sdk27Installed = isSDKInstalled("27.2")
                    }
                }
                .navigationTitle(kind == .sdk ? "编译 SDK" : kind == .deployment ? "最低系统版本" : "C++ 标准")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { pendingPicker = nil }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .alert("SDK 尚未安装", isPresented: Binding(
            get: { showMissingSDK != nil }, set: { if !$0 { showMissingSDK = nil } }
        ), presenting: showMissingSDK) { _ in
            Button("取消", role: .cancel) { showMissingSDK = nil }
        } message: { version in
            Text("iOS \(version) SDK 当前未安装。安装后可返回这里选择。")
        }
        .alert("保存失败", isPresented: .constant(errorMessage != nil), presenting: errorMessage) { _ in
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { message in Text(message) }
        .onReceive(NotificationCenter.default.publisher(for: DylixSDK26Installer.didInstallNotification)
            .receive(on: DispatchQueue.main)) { _ in
            sdk26Installed = isSDKInstalled("26.0")
        }
        .onReceive(NotificationCenter.default.publisher(for: DylixSDK27Installer.didInstallNotification)
            .receive(on: DispatchQueue.main)) { _ in
            sdk27Installed = isSDKInstalled("27.2")
        }
        .onAppear {
            load()
            sdk26Installed = isSDKInstalled("26.0")
            sdk27Installed = isSDKInstalled("27.2")
        }
    }

    // MARK: - Rows

    private func sdkRow(title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                Text(value).foregroundStyle(DylixTheme.secondaryText)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    static let schemeRows: [(id: String, label: String)] = [
        ("rootless", "无根 · iphoneos-arm64"),
        ("rootful", "有根 · iphoneos-arm"),
        ("roothide", "隐根 · iphoneos-arm64e"),
    ]

    private func patternRow(kind: PatternKind, title: String, pattern: String) -> some View {
        Button { editingPattern = kind } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(DylixTheme.secondaryFont.weight(.semibold))
                HStack {
                    Text(pattern.isEmpty ? placeholder(for: kind) : pattern)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(pattern.isEmpty ? DylixTheme.secondaryText : DylixTheme.primaryText)
                        .lineLimit(2)
                    Spacer()
                    Image(systemName: "pencil")
                        .foregroundStyle(DylixTheme.accent)
                }
                .padding(12)
                .background(Color(.tertiarySystemFill))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color(.separator), lineWidth: 1))
                Text(preview(for: kind))
                    .font(DylixTheme.captionFont)
                    .foregroundStyle(DylixTheme.secondaryText)
                Text("点击输入框编辑文件名模板")
                    .font(DylixTheme.footnoteFont)
                    .foregroundStyle(DylixTheme.secondaryText)
            }
        }
        .buttonStyle(.plain)
    }

    private func placeholder(for kind: PatternKind) -> String {
        kind == .deb ? "{name}_{version}_{architecture}" : "{name}"
    }

    // MARK: - Pickers (action sheets, mirroring StudioBuildPreferences)

    private enum PickerKind: String, Identifiable {
        case sdk, deployment, cxx
        var id: String { rawValue }
    }

    private func showSDKPicker(kind: PickerKind) {
        if kind == .sdk {
            sdk26Installed = isSDKInstalled("26.0")
            sdk27Installed = isSDKInstalled("27.2")
        }
        pendingPicker = kind
    }

    @State private var pendingPicker: PickerKind?

    /// Choices mirror StudioBuildPreferences.editSDKSetting / editCxxStandard.
    /// Deployment targets are capped at the selected SDK (original rule).
    private func pickerChoices(for kind: PickerKind) -> [(label: String, value: String?)] {
        switch kind {
        case .sdk:
            var rows: [(String, String?)] = []
            if project != nil { rows.append(("跟随全局", nil)) }
            for value in Self.supportedSDKVersions { rows.append(("iOS \(value)", Optional(value))) }
            return rows
        case .deployment:
            var rows: [(String, String?)] = []
            if project != nil { rows.append(("跟随全局", nil)) }
            for value in ["15.0", "16.0", "16.4", "17.0", "18.0", "26.0", "27.2"] {
                if value.compare(sdkVersion, options: .numeric) != .orderedDescending {
                    rows.append(("iOS \(value)", value))
                }
            }
            return rows
        case .cxx:
            var rows: [(String, String?)] = []
            if project != nil { rows.append(("跟随全局（gnu++17）", nil)) }
            for value in ["c++14", "gnu++14", "c++17", "gnu++17", "c++20", "gnu++20"] {
                rows.append((value, value))
            }
            return rows
        }
    }

    private func pickSDKValue(_ value: String?, kind: PickerKind) {
        // nil = 跟随全局: clear the per-project override.
        if value == nil, let project {
            var manifest = DylixProjectStore.manifest(at: project.root)
            let key: String
            switch kind {
            case .sdk: key = "sdkVersion"
            case .deployment: key = "deploymentTarget"
            case .cxx: key = "cxxStandard"
            }
            manifest.removeValue(forKey: key)
            writeManifest(manifest)
            load()
            return
        }
        guard let value else { return }
        switch kind {
        case .sdk:
            guard isSDKInstalled(value) else { showMissingSDK = value; return }
            sdkVersion = value
        case .deployment:
            deploymentTarget = value
        case .cxx:
            cxxStandard = value
        }
        save()
    }

    // MARK: - Load / save

    private func load() {
        sdk26Installed = isSDKInstalled("26.0")
        sdk27Installed = isSDKInstalled("27.2")
        let eff = effective
        sdkVersion = eff["sdkVersion"] as? String ?? "27.3"
        deploymentTarget = eff["deploymentTarget"] as? String ?? "15.0"
        cxxStandard = eff["cxxStandard"] as? String ?? "gnu++17"
        exportDeb = eff["package"] as? Bool ?? true
        exportDylib = eff["exportDylib"] as? Bool ?? true
        exportIPA = eff["exportIPA"] as? Bool ?? false
        schemes = Set((eff["packageSchemes"] as? [String]) ?? ["rootless"])
        debPattern = (project == nil ? eff["outputPattern-deb"] as? String : DylixProjectStore.manifest(at: project!.root)["outputPattern-deb"] as? String) ?? ""
        dylibPattern = (project == nil ? eff["outputPattern-dylib"] as? String : DylixProjectStore.manifest(at: project!.root)["outputPattern-dylib"] as? String) ?? ""
        if let project {
            let manifest = DylixProjectStore.manifest(at: project.root)
            inheritOutput = manifest["package"] == nil && manifest["exportDylib"] == nil
            inheritSchemes = manifest["packageSchemes"] == nil && manifest["packageScheme"] == nil
        }
    }

    private func outputChanged() {
        inheritOutput = false
        if exportDeb, schemes.isEmpty { schemes = ["rootless"] }
        if !exportDylib, !exportDeb {
            // At least one product, mirroring the original's validation.
            exportDylib = true
            errorMessage = "dylib 与 deb 至少选择一项。"
            return
        }
        save()
    }

    private func applyOutputInheritance() {
        if inheritOutput, let project {
            var manifest = DylixProjectStore.manifest(at: project.root)
            manifest.removeValue(forKey: "package")
            manifest.removeValue(forKey: "exportDylib")
            writeManifest(manifest)
            load()
        } else {
            save()
        }
    }

    private func writeManifest(_ manifest: [String: Any]) {
        guard let project else { return }
        do {
            let data = try JSONSerialization.data(withJSONObject: manifest, options: .prettyPrinted)
            try data.write(to: project.root.appendingPathComponent("MobileCompiler.json"), options: .atomic)
            DylixProjectStore.markSaved(project.root)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        if isGlobal {
            let defaults = UserDefaults.standard
            defaults.set(sdkVersion, forKey: "StudioSDKVersion")
            defaults.set(deploymentTarget, forKey: "StudioDeploymentTarget")
            defaults.set(cxxStandard, forKey: "StudioCxxStandard")
            defaults.set(exportDeb, forKey: "StudioPackage")
            defaults.set(exportDylib, forKey: "StudioExportDylib")
            defaults.set(exportIPA, forKey: "StudioExportIPA")
            defaults.set(Array(schemes), forKey: "StudioPackageSchemes")
            defaults.set(debPattern, forKey: "StudioOutputPattern-deb")
            defaults.set(dylibPattern, forKey: "StudioOutputPattern-dylib")
            return
        }
        guard let project else { return }
        var manifest = DylixProjectStore.manifest(at: project.root)
        if !inheritOutput {
            manifest["package"] = exportDeb
            manifest["exportDylib"] = exportDylib
        }
        manifest["exportIPA"] = exportIPA
        if !inheritSchemes {
            manifest["packageSchemes"] = Array(schemes)
        } else {
            manifest.removeValue(forKey: "packageSchemes")
        }
        if debPattern.isEmpty { manifest.removeValue(forKey: "outputPattern-deb") }
        else { manifest["outputPattern-deb"] = debPattern }
        if dylibPattern.isEmpty { manifest.removeValue(forKey: "outputPattern-dylib") }
        else { manifest["outputPattern-dylib"] = dylibPattern }
        // Validate like ValidateProjectOptions: schemes valid + non-empty.
        if exportDeb, schemes.isEmpty {
            errorMessage = "packageSchemes 至少选择一项"
            return
        }
        writeManifest(manifest)
    }

    // MARK: - Template preview

    private func preview(for kind: PatternKind) -> String {
        let pattern = (kind == .deb ? debPattern : dylibPattern)
        let template = pattern.isEmpty ? placeholder(for: kind) : pattern
        let name = project.map { DylixProjectStore.displayName(at: $0.root) } ?? "我的插件"
        let product = "MyTweak"
        let version = "1.2.3"
        let now = Date()
        let dateFmt = DateFormatter(); dateFmt.dateFormat = "yyyyMMdd"
        let timeFmt = DateFormatter(); timeFmt.dateFormat = "HHmmss"
        let scheme = schemes.sorted().first ?? "rootless"
        let arch = scheme == "rootful" ? "arm" : scheme == "roothide" ? "arm64e" : "arm64"
        return template
            .replacingOccurrences(of: "{name}", with: name)
            .replacingOccurrences(of: "{product}", with: product)
            .replacingOccurrences(of: "{version}", with: version)
            .replacingOccurrences(of: "{platform}", with: "iphoneos")
            .replacingOccurrences(of: "{packageArch}", with: arch)
            .replacingOccurrences(of: "{scheme}", with: scheme)
            .replacingOccurrences(of: "{arch}", with: arch)
            .replacingOccurrences(of: "{date}", with: dateFmt.string(from: now))
            .replacingOccurrences(of: "{time}", with: timeFmt.string(from: now))
            .replacingOccurrences(of: "{package}", with: "com.example.\(product.lowercased())")
            .replacingOccurrences(of: "{author}", with: "Developer")
            .replacingOccurrences(of: "{architecture}", with: arch)
            + (kind == .deb ? ".deb" : ".dylib")
    }

    // MARK: - SDK availability

    /// 26.0 的可用性判据：已解压安装或已校验的下载包都算可选。
    static func sdk26IsAvailable(installed: Bool, verifiedArchive: Bool) -> Bool {
        installed || verifiedArchive
    }

    /// 交给 DylixCore 注册表判定（TMCSDKIsAvailable）：16.4 随包内嵌即就绪；
    /// 其余按需下载版本需已解压（<stem>Installed 内 .complete 标记）或已下载
    /// 并校验；未知版本一律不可选。
    private func isSDKInstalled(_ version: String) -> Bool {
        let cacheRoot = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
        return TMCSDKIsAvailable(Bundle.main, cacheRoot, version)
    }
}

// MARK: - Pattern editor (StudioValueEditor)

/// Half-sheet monospaced editor for a filename template, mirroring
/// StudioValueEditor (12pt radius, 1pt separator border, 14/12 insets).
struct DylixPatternEditor: View {
    let kind: DylixBuildPreferencesView.PatternKind
    @Binding var debPattern: String
    @Binding var dylibPattern: String
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("留空跟随全局。支持 {name}、{version}、{platform}、{packageArch}、{scheme} 等模板参数；点完成后自动保存。")
                .font(DylixTheme.captionFont)
                .foregroundStyle(DylixTheme.secondaryText)
            TextEditor(text: $text)
                .font(.system(size: 15, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
                .background(DylixTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: DylixTheme.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DylixTheme.cardRadius, style: .continuous)
                    .strokeBorder(Color(.separator), lineWidth: 1))
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .navigationTitle(kind == .deb ? "DEB 文件名" : "动态库文件名")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if kind == .deb { debPattern = value } else { dylibPattern = value }
                    onSave()
                    dismiss()
                }
            }
        }
        .onAppear {
            text = kind == .deb ? debPattern : dylibPattern
        }
    }
}
