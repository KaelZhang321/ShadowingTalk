import SwiftUI
import ShadowCore

private struct SelectionContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 划词浮窗内容：紧凑输入 / 译文 / 词典 / 语法纠错与原文替换。
struct SelectionCardView: View {
    @ObservedObject var viewModel: SelectionPanelViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if viewModel.isManual {
                    manualInput
                } else {
                    sourceBlock
                }

                if viewModel.isRevisionMode {
                    revisionContent
                } else {
                    translationContent
                    wordContent
                    grammarContent
                }

                if let error = viewModel.errorMessage, !error.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                        Text(error).font(.system(size: 11.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Theme.red)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xFFF1F2)))
                }

                footerActions
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: SelectionContentHeightKey.self, value: proxy.size.height)
                }
            )
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.borderGray, lineWidth: 1))
        .textSelection(.enabled)
        .onPreferenceChange(SelectionContentHeightKey.self) { height in
            viewModel.setMeasuredContentHeight(height)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Theme.greenTint).frame(width: 28, height: 28)
                Image(systemName: viewModel.isRevisionMode ? "checkmark.seal.fill" : "character.book.closed.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.brandGreenDark)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.isRevisionMode ? "语法纠错" : "划词翻译")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Theme.heading)
                if !viewModel.sourceLabel.isEmpty {
                    Text(viewModel.sourceLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            iconButton(viewModel.isPinned ? "pin.fill" : "pin", help: viewModel.isPinned ? "取消固定" : "固定浮窗") {
                viewModel.togglePinned()
            }
            if !viewModel.isManual {
                iconButton("square.and.pencil", help: "手动编辑文字") {
                    viewModel.beginManualEdit()
                }
            }
            iconButton("xmark", help: "关闭浮窗") {
                viewModel.close()
            }
        }
    }

    private func iconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.softGray.opacity(0.8)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Input / Source

    private var manualInput: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("输入要翻译或纠错的单词、句子…", text: $viewModel.query, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1...4)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderGray))
                .onSubmit { viewModel.submitManual() }
            HStack(spacing: 8) {
                Button("翻译") {
                    viewModel.isRevisionMode = false
                    viewModel.submitManual()
                }
                .toyPrimary(Theme.brandGreen, fontSize: 12)
                Button("语法纠错") {
                    viewModel.startRevisionMode()
                }
                .toyOutline(Theme.textPrimary, fontSize: 12)
            }
        }
    }

    private var sourceBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Text(viewModel.query)
                    .font(.system(size: viewModel.isRevisionMode ? 14 : 15, weight: .bold))
                    .foregroundStyle(Theme.heading)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(viewModel.isRevisionMode ? 5 : 4)
                Spacer(minLength: 4)
                iconButton("speaker.wave.2.fill", help: "朗读原文") { viewModel.speakSource() }
            }
            if let context = viewModel.contextSentence, !context.isEmpty, context != viewModel.query {
                Text("原句：\(context)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.surface2))
    }

    // MARK: Translation

    @ViewBuilder private var translationContent: some View {
        if viewModel.isLoadingTranslation {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在翻译…").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
            }
        } else if let translation = viewModel.translation, !translation.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("译文").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                    if !viewModel.translationProviderLabel.isEmpty {
                        BrandBadge(text: viewModel.translationProviderLabel, color: Theme.brandGreen)
                    }
                    Spacer()
                    iconButton("doc.on.doc", help: "复制译文") { viewModel.copyTranslation() }
                    iconButton("speaker.wave.2", help: "朗读译文") { viewModel.speakTranslation() }
                }
                Text(translation)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.heading)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.greenTint.opacity(0.65)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.brandGreen.opacity(0.25)))
        }
    }

    // MARK: Word insight (local dictionary / morphology)

    @ViewBuilder private var wordContent: some View {
        if let insight = viewModel.wordInsight, !viewModel.isRevisionMode {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(insight.raw.isEmpty ? insight.lemma : insight.raw)
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(Theme.heading)
                    if !insight.ipa.isEmpty {
                        Text(insight.ipa.contains("BrE") ? insight.ipa : "/\(insight.ipa)/")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button("加入生词本") { viewModel.collectCurrentWord() }
                        .toyOutline(Theme.brandGreenDark, fontSize: 11)
                }
                if !insight.primaryMeaning.isEmpty {
                    Text(insight.primaryMeaning)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(insight.meaningSource.displayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                if let morphology = insight.morphology, let root = morphology.rootLabel, !root.isEmpty {
                    Text("词根家族：\(root)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                if !insight.relatedWords.isEmpty {
                    Text("关联词：" + insight.relatedWords.prefix(4).map(\.word).joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.warmCardBg))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.warmCardStroke))
        }
    }

    // MARK: Grammar check (Harper local + optional LanguageTool)

    @ViewBuilder private var grammarContent: some View {
        if viewModel.isEnglish {
            let issues = viewModel.revisionIssues
            if viewModel.isCheckingRevision && viewModel.revisionResult == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在检查语法…").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
                }
            } else if let result = viewModel.revisionResult {
                if issues.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.brandGreen)
                        Text("未发现语法或拼写问题").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                        Spacer()
                        if viewModel.isCheckingRevision {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint.opacity(0.55)))
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            Image(systemName: "text.badge.checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.orangeDeep)
                            Text("语法纠错").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.orangeDeep)
                            Text("\(issues.count)").font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Theme.orangeAccent))
                            if viewModel.isCheckingRevision { ProgressView().controlSize(.mini) }
                            Spacer()
                            ForEach(result.activeSources, id: \.rawValue) { source in
                                BrandBadge(text: source.displayName, color: source == .harperLocal ? Theme.brandGreen : Theme.primaryBlue)
                            }
                        }
                        ForEach(Array(issues.prefix(6))) { issue in
                            issueRow(issue)
                        }
                        if issues.count > 6 {
                            Text("还有 \(issues.count - 6) 条问题，可复制修正句或打开查词详情。")
                                .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                        }
                        if viewModel.hasFixableIssues {
                            HStack(spacing: 8) {
                                if viewModel.allowsReplaceInOriginal {
                                    Button("一键修正并替换原文") { viewModel.replaceAllAndReplace() }
                                        .toyPrimary(Theme.orangeAccent, shadow: Theme.orangeDeep, fontSize: 12)
                                } else {
                                    Button("复制修正句") { viewModel.copyCorrected() }
                                        .toyPrimary(Theme.orangeAccent, shadow: Theme.orangeDeep, fontSize: 12)
                                }
                                if viewModel.allowsReplaceInOriginal {
                                    Button("复制修正句") { viewModel.copyCorrected() }
                                        .toyOutline(Theme.textPrimary, fontSize: 11)
                                }
                                if viewModel.isRevisionMode {
                                    Button("返回翻译") { viewModel.switchToTranslationMode() }
                                        .toyOutline(Theme.primaryBlueDark, fontSize: 11)
                                }
                            }
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0xFFFBEB)))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: 0xF59E0B).opacity(0.35)))
                }
            }
        }
    }

    private func issueRow(_ issue: RevisionIssue) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(issue.category.displayName)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.orangeDeep)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Theme.orangeAccent.opacity(0.14)))
                Text(issue.shortMessage.isEmpty ? issue.message : issue.shortMessage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text(issue.originalText)
                    .font(.system(size: 12, weight: .semibold))
                    .strikethrough(true, color: Theme.red)
                    .foregroundStyle(Theme.red)
                    .lineLimit(1)
                if !issue.replacements.isEmpty {
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    ForEach(Array(issue.replacements.prefix(3).enumerated()), id: \.offset) { _, replacement in
                        Button(replacement) {
                            viewModel.applySingleAndReplace(issue: issue, replacement: replacement)
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.brandGreenDark)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.greenTint))
                        .overlay(Capsule().strokeBorder(Theme.brandGreen.opacity(0.3)))
                        .buttonStyle(.plain)
                        .help(viewModel.allowsReplaceInOriginal ? "替换原文为「\(replacement)」" : "复制修正句")
                    }
                }
            }
            if !issue.message.isEmpty && !issue.shortMessage.isEmpty && issue.message != issue.shortMessage {
                Text(issue.message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.8)))
    }

    // MARK: Revision mode content

    @ViewBuilder private var revisionContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("修正后").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                Spacer()
                iconButton("doc.on.doc", help: "复制修正句") { viewModel.copyCorrected() }
                iconButton("speaker.wave.2", help: "朗读修正句") { viewModel.speakCorrected() }
            }
            Text(viewModel.hasFixableIssues ? viewModel.correctedText : viewModel.query)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(viewModel.hasFixableIssues ? Theme.brandGreenDark : Theme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint.opacity(0.55)))
        }
        grammarContent
    }

    // MARK: Footer

    private var footerActions: some View {
        HStack(spacing: 8) {
            if SelectionPanelViewModel.isWordLike(viewModel.query) {
                Button {
                    viewModel.openInWordLookup()
                } label: {
                    Label("打开查词详情", systemImage: "arrow.up.right.square")
                }
                .toyOutline(Theme.primaryBlueDark, fontSize: 11.5)
            }
            if !viewModel.isRevisionMode && viewModel.isEnglish {
                Button {
                    viewModel.startRevisionMode()
                } label: {
                    Label("语法纠错", systemImage: "checkmark.seal")
                }
                .toyOutline(Theme.orangeDeep, fontSize: 11.5)
            }
            Spacer(minLength: 0)
            if viewModel.isRevisionMode {
                Button("返回翻译") { viewModel.switchToTranslationMode() }
                    .toyOutline(Theme.textPrimary, fontSize: 11.5)
            }
        }
    }
}
