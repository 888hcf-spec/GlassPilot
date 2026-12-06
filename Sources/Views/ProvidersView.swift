import SwiftUI

// MARK: - Providers view

struct ProvidersView: View {
    @EnvironmentObject var providerStore: ProviderStore
    @State private var editing: ProviderConfig?
    @State private var showingAdd = false

    var body: some View {
        List {
            Section {
                ForEach(providerStore.configs) { config in
                    Button {
                        editing = config
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(config.name)
                                        .font(.body)
                                    if providerStore.defaultConfig?.id == config.id {
                                        Text("默认")
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(GlassAccent.blue, in: Capsule())
                                    }
                                }
                                Text("\(config.kind.displayName) · \(config.model)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if config.hasKey {
                                Image(systemName: "key.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else {
                                Text("未填 Key")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .swipeActions {
                        Button("设为默认") {
                            providerStore.setDefault(config)
                        }
                        .tint(GlassAccent.blue)
                        Button("删除", role: .destructive) {
                            providerStore.remove(config)
                        }
                    }
                }
            } header: {
                Text("模型配置")
            } footer: {
                Text("API Key 只存本机 Keychain，不会上传到任何地方。")
            }
        }
        .navigationTitle("模型")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(item: $editing) { config in
            ProviderEditView(config: config)
        }
        .sheet(isPresented: $showingAdd) {
            ProviderEditView(config: nil)
        }
    }
}

// MARK: - Provider edit view

struct ProviderEditView: View {
    @EnvironmentObject var providerStore: ProviderStore
    @Environment(\.dismiss) private var dismiss

    @State var config: ProviderConfig
    @State private var apiKey: String = ""
    @State private var showKey = false
    @State private var testResult: String?
    @State private var isTesting = false
    @State private var isNew: Bool

    init(config: ProviderConfig?) {
        if let config {
            self._config = State(initialValue: config)
            self._isNew = State(initialValue: false)
        } else {
            self._config = State(initialValue: ProviderConfig(kind: .deepSeek))
            self._isNew = State(initialValue: true)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("供应商") {
                    Picker("类型", selection: $config.kind) {
                        ForEach(ProviderKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .onChange(of: config.kind) { _, newKind in
                        config.baseURL = newKind.defaultBaseURL
                        config.model = newKind.defaultModels.first ?? ""
                        config.name = newKind.displayName
                    }
                    TextField("名称", text: $config.name)
                    TextField("Base URL", text: $config.baseURL)
                        .autocapitalization(.none)
                        .autocorrectionDisabled(true)
                    TextField("模型名称", text: $config.model)
                        .autocapitalization(.none)
                        .autocorrectionDisabled(true)
                    Text(config.kind.keyHelp)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("API Key") {
                    HStack {
                        if showKey {
                            TextField("API Key", text: $apiKey)
                                .autocapitalization(.none)
                                .autocorrectionDisabled(true)
                        } else {
                            SecureField("API Key", text: $apiKey)
                                .autocapitalization(.none)
                                .autocorrectionDisabled(true)
                        }
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                        }
                    }
                    if !apiKey.isEmpty {
                        Button("清除 Key") {
                            apiKey = ""
                            providerStore.clearKey(for: config)
                        }
                        .foregroundStyle(.red)
                    }
                }
                Section("参数") {
                    Stepper("温度：\(config.temperature, specifier: "%.1f")", value: $config.temperature, in: 0...2, step: 0.1)
                    Stepper("最大 Tokens：\(config.maxTokens)", value: $config.maxTokens, in: 256...32000, step: 256)
                    Toggle("启用", isOn: $config.enabled)
                }
                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            if isTesting { ProgressView().controlSize(.small) }
                            Text(isTesting ? "测试中…" : "测试连接")
                        }
                    }
                    .disabled(isTesting)
                    if let testResult {
                        Text(testResult)
                            .font(.callout)
                            .foregroundStyle(testResult.hasPrefix("连接成功") ? .green : .red)
                    }
                }
            }
            .navigationTitle(isNew ? "添加模型" : "编辑模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        save()
                        dismiss()
                    }
                }
            }
            .onAppear {
                apiKey = KeychainStore.shared.load(forKey: config.keychainKey) ?? ""
            }
        }
    }

    private func save() {
        if isNew {
            providerStore.add(config)
        } else {
            providerStore.update(config)
        }
        if !apiKey.isEmpty {
            providerStore.setKey(apiKey, for: config)
        }
    }

    private func test() async {
        isTesting = true
        defer { isTesting = false }
        let testConfig = config
        if isNew {
            // 先保存再测（Key 要进 Keychain 才能测）
            providerStore.add(testConfig)
            isNew = false
        } else {
            providerStore.update(testConfig)
        }
        if !apiKey.isEmpty {
            providerStore.setKey(apiKey, for: testConfig)
        }
        testResult = await providerStore.testConnection(config: testConfig)
    }
}
