import SwiftUI
import AppKit
import ShadowCore

/// 练习页右栏第 4 个页签「对话」：AI 围绕当前句陪练问答 + Prompt 自定义卡片一键运行。
struct PracticeChatPanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession

    @State private var subTab = 0 // 0 AI 对话 / 1 Prompt 卡片
    @State private var input = ""

    private let quickQuestions = [
        "这句为什么这么表达？",
        "给我 2 个同场景替换句",
        "跟读发音要注意什么？",
        "换成更日常的口语怎么说？",
    ]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                segBtn(0, "AI 对话")
                segBtn(1, "Prompt 卡片")
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 11).fill(Theme.softGray))

            if subTab == 1 {
                PromptRunnerInlinePanel(session: session)
            } else {
                chatBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func segBtn(_ tag: Int, _ title: String) -> some View {
        Button { subTab = tag } label: {
            Text(title).font(.system(size: 12, weight: .bold))
                .foregroundStyle(subTab == tag ? Theme.brandGreenDark : Theme.textSecondary)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(subTab == tag ? Color.white : Color.clear))
                .shadow(color: subTab == tag ? Color.black.opacity(0.05) : Color.clear, radius: 2, x: 0, y: 1)
        }.buttonStyle(.plain)
    }

    private var chatBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = session.curSentence {
                VStack(alignment: .leading, spacing: 4) {
                    Text("围绕这句聊").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                    Text(s.text).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Theme.heading)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11).fill(Theme.greenTint.opacity(0.65)))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if session.chatMessages.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("哪里不懂直接问，比如：").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                FlowLayout(spacing: 6, rowSpacing: 6, alignment: .leading) {
                                    ForEach(quickQuestions, id: \.self) { q in
                                        Button { session.askSentenceChat(q) } label: {
                                            Text(q).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
                                                .padding(.horizontal, 9).padding(.vertical, 5)
                                                .background(Capsule().fill(Theme.skyLight))
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(10)
                        }
                        ForEach(session.chatMessages) { turn in
                            HStack {
                                if turn.role == "user" { Spacer(minLength: 30) }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(turn.text).font(.system(size: 12.5))
                                        .foregroundStyle(turn.role == "user" ? Color.white : Theme.textPrimary)
                                        .textSelection(.enabled).lineSpacing(3)
                                }
                                .padding(11)
                                .background(RoundedRectangle(cornerRadius: 13).fill(turn.role == "user" ? Theme.brandGreen : Theme.warmCardBg))
                                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(turn.role == "user" ? Color.clear : Theme.warmCardStroke, lineWidth: 1))
                                if turn.role != "user" {
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(turn.text, forType: .string)
                                    } label: { Image(systemName: "doc.on.doc").font(.system(size: 10)).foregroundStyle(Theme.textSecondary) }
                                    .buttonStyle(.plain)
                                }
                                if turn.role != "user" { Spacer(minLength: 20) }
                            }
                            .id(turn.id)
                        }
                        if session.chatLoading {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("教练正在想怎么讲最清楚…").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .padding(2)
                }
                .onChange(of: session.chatMessages.count) { _ in
                    if let last = session.chatMessages.last?.id {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                TextField("针对当前句提问…", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { send() }
                Button { send() } label: {
                    Image(systemName: "paperplane.fill").font(.system(size: 13, weight: .bold))
                }
                .toyPrimary(Theme.brandGreen, fontSize: 13)
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.chatLoading)
            }
        }
    }

    private func send() {
        let q = input
        input = ""
        session.askSentenceChat(q)
    }
}
