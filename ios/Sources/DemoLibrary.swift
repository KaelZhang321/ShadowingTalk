import Foundation

enum DemoLibrary {
    /// All examples are original writing. There are deliberately no bundled media files.
    static let items: [Material] = [Material.demo] + [
        ("daily", "生活 · 留一点从容", "日常的小节奏", [
            ("I leave a little space in my morning.", "我给早晨留了一点空闲。"),
            ("A quiet walk helps me notice the day.", "安静地走一走，能让我留意这一天。"),
            ("There is no need to rush every moment.", "不必让每一刻都匆匆忙忙。")]),
        ("work", "工作 · 把想法说清楚", "合作与沟通", [
            ("Let us agree on one clear goal.", "让我们先确定一个清楚的目标。"),
            ("I can share a first draft this afternoon.", "我今天下午可以分享第一版草稿。"),
            ("Your question helped us see the next step.", "你的问题帮我们看清了下一步。")]),
        ("travel", "旅行 · 走进一座新城市", "出发与问路", [
            ("Is there a quiet route to the river?", "有没有一条通往河边的安静路线？"),
            ("I would like to explore the old neighborhood.", "我想逛逛老街区。"),
            ("We can take our time and follow the signs.", "我们可以慢慢走，跟着路标前进。")]),
        ("study", "学习 · 让好奇心带路", "提问与理解", [
            ("I write down one question after each lesson.", "每节课后我会写下一个问题。"),
            ("A simple example can make an idea clearer.", "一个简单的例子能让想法更清楚。"),
            ("I learn more when I explain it in my own words.", "用自己的话解释时，我学得更多。")]),
        ("nature", "自然 · 看见季节的变化", "观察与描述", [
            ("The light changes slowly across the garden.", "光线在花园里慢慢变化。"),
            ("New leaves appear after a few warm days.", "暖和几天后，新叶长了出来。"),
            ("Even a small garden has a story to tell.", "即使小小的花园，也有自己的故事。")])
    ].map { id, title, section, pairs in
        Material(id: "builtin-" + id, title: title, version: 1, updatedAt: "", media: nil,
            sections: [.init(id: id, title: section, sentences: pairs.enumerated().map { index, pair in
                .init(id: "\(id)-\(index)", text: pair.0, translation: pair.1, startMs: index * 4500, endMs: (index + 1) * 4500)
            })])
    }
}
