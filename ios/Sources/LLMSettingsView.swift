import SwiftUI

/// Settings screen for configuring remote OpenAI-compatible LLM providers (DeepSeek default, Qwen, Doubao, Custom).
struct LLMSettingsView: View {
    @ObservedObject private var config = LLMConfigStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var draftBaseURL = ""
    @State private var draftModel = ""
    @State private var draftAPIKey = ""
    @State private var draftPrompt = ""
    @State private var showKey = false
    @State private var testing = false
    @State private var feedback: (text: String, isError: Bool)?
    @State private var confirmClearKey = false

    var onSaved: (() -> Void)? = nil

    var body: some View {
        PageScroll(spacing: 20, accent: Brand.violet) {
            headerSection
            providerSection
            credentialsSection
            promptSection
            actionsSection
        }
        .navigationTitle("大模型配置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { syncDraftFromStore() }
        .confirmationDialog("清除 \(config.selectedProvider.displayName) 密钥？", isPresented: $confirmClearKey) {
            Button("清除密钥", role: .destructive) {
                config.clearCurrentAPIKey()
                draftAPIKey = ""
                feedback = ("已清除 \(config.selectedProvider.displayName) 的本机钥匙串密钥。", false)
                Haptics.selection()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("OPENAI PROTOCOL · AI TUTOR")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Brand.violet)
            Text("大模型 AI 精讲配置")
                .pageTitle()
                .foregroundStyle(Brand.ink)
            Text("默认仅使用标准 OpenAI Chat Completions 协议（HTTPS），支持 DeepSeek（默认）、千问与豆包；API 密钥仅保存在本机 iOS 钥匙串中，不上传云端。")
                .footnoteText()
                .foregroundStyle(Brand.muted)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var providerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("服务商（OpenAI 协议）")
                .font(.system(size: 12, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Brand.muted)
                .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(LLMProvider.allCases) { provider in
                    let selected = config.selectedProvider == provider
                    let hasKey = config.hasKey(for: provider)
                    Button {
                        config.selectProvider(provider)
                        syncDraftFromStore()
                        feedback = nil
                        Haptics.selection()
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(provider.displayName)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(selected ? Brand.ink : Brand.secondaryInk)
                                Spacer(minLength: 2)
                                if hasKey {
                                    Circle().fill(Brand.success).frame(width: 7, height: 7)
                                }
                            }
                            Text(provider == .deepseek ? "默认 · OpenAI 协议" : provider.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(Brand.muted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                        .background(selected ? Brand.violetSurface : Brand.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(selected ? Brand.violet : Brand.cardLine, lineWidth: selected ? 1.5 : 0.75)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.97))
                }
            }
        }
    }

    private var credentialsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(config.selectedProvider.displayName) 连接与密钥")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Brand.muted)
                Spacer()
                Button("恢复默认地址与模型") {
                    config.resetProviderDefaults()
                    draftBaseURL = config.baseURL
                    draftModel = config.model
                    feedback = ("已恢复 \(config.selectedProvider.displayName) 默认接口地址与模型。", false)
                    Haptics.selection()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.cyan)
            }
            .padding(.horizontal, 4)

            PaperCard {
                VStack(alignment: .leading, spacing: 14) {
                    // API Key
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("API Key（密钥）")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Brand.ink)
                            Spacer()
                            Badge("Keychain 加密", color: Brand.success)
                        }
                        HStack(spacing: 8) {
                            Group {
                                if showKey {
                                    TextField("sk-...", text: $draftAPIKey)
                                } else {
                                    SecureField("sk-...", text: $draftAPIKey)
                                }
                            }
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(Brand.ink)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                            Button {
                                showKey.toggle()
                                Haptics.selection()
                            } label: {
                                Image(systemName: showKey ? "eye.slash.fill" : "eye.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Brand.muted)
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 46)
                        .background(Brand.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Brand.line, lineWidth: AppMetrics.hairline))
                    }

                    // Base URL
                    VStack(alignment: .leading, spacing: 6) {
                        Text("OpenAI 兼容接口地址（Base URL）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.ink)
                        TextField(config.selectedProvider.defaultBaseURL, text: $draftBaseURL)
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(Brand.ink)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Brand.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Brand.line, lineWidth: AppMetrics.hairline))
                        Text("自动拼接 /chat/completions（仅允许 HTTPS）。")
                            .font(.system(size: 11))
                            .foregroundStyle(Brand.tertiary)
                    }

                    // Model ID + quick chips
                    VStack(alignment: .leading, spacing: 8) {
                        Text("模型名称（Model / Endpoint ID）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.ink)
                        TextField(config.selectedProvider.defaultModel, text: $draftModel)
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(Brand.ink)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Brand.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Brand.line, lineWidth: AppMetrics.hairline))

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(config.selectedProvider.suggestedModels, id: \.self) { m in
                                    let active = draftModel.trimmingCharacters(in: .whitespacesAndNewlines) == m
                                    Button {
                                        draftModel = m
                                        Haptics.selection()
                                    } label: {
                                        Text(m)
                                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(active ? Color.white : Brand.secondaryInk)
                                            .padding(.horizontal, 10)
                                            .frame(minHeight: 30)
                                            .background(active ? Brand.violet : Brand.surface2, in: Capsule())
                                    }
                                    .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                                }
                            }
                        }
                        Text(config.selectedProvider.modelHint)
                            .font(.system(size: 11))
                            .foregroundStyle(Brand.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("精讲提示词（可选自定义）")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Brand.muted)
                Spacer()
                if !draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("恢复内置提示词") {
                        draftPrompt = ""
                        Haptics.selection()
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.cyan)
                }
            }
            .padding(.horizontal, 4)

            PaperCard {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $draftPrompt)
                        .font(.system(size: 13))
                        .foregroundStyle(Brand.ink)
                        .frame(minHeight: 84)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Brand.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Brand.line, lineWidth: AppMetrics.hairline))
                    Text("留空则使用内置口语教练提示词（核心词块 / 句型语法 / 连读弱读节奏 / 地道替换）。")
                        .font(.system(size: 11))
                        .foregroundStyle(Brand.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let feedback {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedback.isError ? Brand.red : Brand.success)
                        .padding(.top, 2)
                    Text(feedback.text)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(feedback.isError ? Brand.red : Brand.success)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentSurface(padding: 12, radius: 14)
            }

            Button {
                saveDraft()
            } label: {
                Text("保存配置")
            }
            .buttonStyle(PrimaryButtonStyle(accent: Brand.violet))

            Button {
                Task { await testConnection() }
            } label: {
                HStack(spacing: 8) {
                    if testing { ProgressView().controlSize(.small).tint(Brand.violet) }
                    Text(testing ? "正在测试连通性…" : "测试远端模型连接")
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(testing)

            if !draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || config.hasKey(for: config.selectedProvider) {
                Button {
                    confirmClearKey = true
                } label: {
                    Text("清除当前服务商密钥")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Brand.red)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Brand.red.opacity(0.10), in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(testing)
            }
        }
    }

    private func syncDraftFromStore() {
        draftBaseURL = config.baseURL
        draftModel = config.model
        draftAPIKey = config.apiKey
        draftPrompt = config.customSystemPrompt
    }

    @discardableResult
    private func saveDraft() -> Bool {
        do {
            _ = try config.save(
                baseURL: draftBaseURL,
                model: draftModel,
                apiKey: draftAPIKey,
                customSystemPrompt: draftPrompt
            )
            let msg = config.isConfigured
                ? "已保存 \(config.selectedProvider.displayName)（\(config.model)）配置，现在可直接使用 AI 精讲。"
                : "已保存接口与模型；填入 API Key 后即可调用远端 AI 精讲。"
            feedback = (msg, false)
            Haptics.success()
            onSaved?()
            return true
        } catch {
            feedback = (error.localizedDescription, true)
            Haptics.warning()
            return false
        }
    }

    private func testConnection() async {
        guard saveDraft() else { return }
        guard config.isConfigured else {
            feedback = ("请先填入 API Key 再测试连接。", true)
            Haptics.warning()
            return
        }
        testing = true
        feedback = nil
        defer { testing = false }
        let start = Date()
        do {
            let reply = try await AIService.shared.testConnection()
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            feedback = ("连接成功（\(ms) ms）· 模型：\(reply.model) · 返回：\(reply.preview)", false)
            Haptics.success()
        } catch {
            feedback = (error.localizedDescription, true)
            Haptics.warning()
        }
    }
}
