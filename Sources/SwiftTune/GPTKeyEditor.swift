import SwiftUI
import SwiftTuneCore

/// Shared by Settings and the workbench sheet. Testing uses the draft without saving it.
struct GPTKeyEditor: View {
    private enum KeyField: Hashable { case hidden, visible }
    @ObservedObject var model: AppModel
    var saveTitle = "保存密钥"
    var close: (() -> Void)?
    @State private var baseURL = ""
    @State private var modelName = ""
    @State private var key = ""
    @State private var keyVisible = false
    @State private var testing = false
    @State private var feedback: String?
    @State private var succeeded = false
    @State private var testTask: Task<Void, Never>?
    @FocusState private var focusedKeyField: KeyField?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            field("API Base URL") {
                TextField("API Base URL", text: draft($baseURL), prompt: Text("https://api.openai.com/v1"))
            }
            field("模型") {
                TextField("模型", text: draft($modelName), prompt: Text("gpt-4o-mini"))
            }
            field("API Key") {
                HStack(spacing: 8) {
                    Group {
                        if keyVisible {
                            TextField("API Key", text: draft($key), prompt: Text("粘贴 sk-... 密钥"))
                                .focused($focusedKeyField, equals: .visible)
                        } else {
                            SecureField("API Key", text: draft($key), prompt: Text("粘贴 sk-... 密钥"))
                                .focused($focusedKeyField, equals: .hidden)
                        }
                    }.textContentType(.password).privacySensitive()
                    IconButton(symbol: keyVisible ? "eye.slash" : "eye", help: keyVisible ? "隐藏密钥" : "显示密钥") {
                        keyVisible.toggle(); focusedKeyField = keyVisible ? .visible : .hidden
                    }
                }
            }
            Text("密钥仅保存在这台 Mac 的钥匙串。保存后会自动启用 GPT 歌单解析。").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button(saveTitle, action: saveKey).buttonStyle(.borderedProminent)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || testing)
                Button("测试连接", action: testConnection).buttonStyle(.bordered)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || testing)
                if model.hasAPIKey { Button("清除", action: clearKey).disabled(testing) }
                if let close { Spacer(); Button("关闭", action: close).keyboardShortcut(.cancelAction) }
            }
            if testing {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在测试连接…").font(.caption).foregroundStyle(.secondary) }
            } else if let feedback {
                Label(feedback, systemImage: succeeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.caption).foregroundStyle(succeeded ? Color.green : .red)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("gpt-api-status")
            }
            Text("测试优先验证模型列表；接口不支持时发送最小测试请求。").font(.caption2).foregroundStyle(.tertiary)
        }
        .onAppear {
            baseURL = model.settings.apiBaseURL; modelName = model.settings.model; key = KeychainStore.read()
            feedback = nil; keyVisible = false; focusedKeyField = close != nil ? .hidden : nil
        }
        .onDisappear { testTask?.cancel(); key = ""; keyVisible = false }
    }

    func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content().labelsHidden().multilineTextAlignment(.leading)
                .textFieldStyle(.roundedBorder).controlSize(.large).disabled(testing)
        }
    }
    func draft(_ binding: Binding<String>) -> Binding<String> {
        Binding(get: { binding.wrappedValue }, set: { feedback = nil; binding.wrappedValue = $0 })
    }
    func saveKey() {
        do {
            try model.saveAPIKey(key)
            model.settings.apiBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            model.settings.model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
            model.save()
            key = key.trimmingCharacters(in: .whitespacesAndNewlines)
            succeeded = true; feedback = "密钥已保存，GPT 已启用"
        } catch { succeeded = false; feedback = error.localizedDescription }
    }
    func clearKey() {
        do {
            try model.saveAPIKey(""); key = ""; keyVisible = false
            succeeded = true; feedback = "密钥已清除，已切换本地解析"
        } catch { succeeded = false; feedback = error.localizedDescription }
    }
    func testConnection() {
        var settings = model.settings; settings.apiBaseURL = baseURL; settings.model = modelName
        let client = AITracklistClient(settings: settings, apiKey: key)
        feedback = nil; testing = true
        testTask = Task {
            defer { testing = false; testTask = nil }
            do {
                let result = try await client.testConnection()
                try Task.checkCancellation()
                succeeded = true; feedback = result
            } catch is CancellationError {} catch { succeeded = false; feedback = error.localizedDescription }
        }
    }
}

struct GPTKeyConfigurationSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "key.fill").font(.title2).foregroundStyle(.indigo)
                    .frame(width: 42, height: 42).background(.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text("GPT API Key 配置").font(.title2.weight(.semibold))
                    Text("粘贴密钥，开启 GPT 歌单解析。").font(.callout).foregroundStyle(.secondary)
                }
            }
            GPTKeyEditor(model: model, saveTitle: "保存并启用", close: { dismiss() })
        }.padding(26).frame(width: 540).tint(.indigo)
    }
}
