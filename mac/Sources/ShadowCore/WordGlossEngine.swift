import Foundation
import NaturalLanguage
import os

// MARK: - 词下释义与短语/意群对应引擎
//
// 解决「Anki 721 词未收录的词（如 morning）下方空白」「good morning 只有 good 有中文」、
// 以及多义词在口语语境里取义生硬的问题。全部本机离线计算，带线程安全缓存，不联网。
// 分层顺序：语境微调 → 口语常用词精编表 → Anki 短释义 → 扩展内置词条 → 词形还原后重查 → 系统词典中文清洗。

public enum WordGlossEngine {
    private static let cache = OSAllocatedUnfairLock(initialState: [String: String]())
    private static let phraseCache = OSAllocatedUnfairLock(initialState: [String: String]())

    // 常用缩略词与词尾碎片
    private static let contractions: [String: String] = [
        "i'm": "我是", "you're": "你是", "we're": "我们是", "they're": "他们是",
        "he's": "他是", "she's": "她是", "it's": "它是", "that's": "那是",
        "there's": "这里有", "here's": "这里有", "what's": "是什么", "who's": "是谁",
        "let's": "让我们", "don't": "不", "doesn't": "不", "didn't": "没",
        "can't": "不能", "cannot": "不能", "couldn't": "不能", "won't": "不会",
        "wouldn't": "不会", "isn't": "不是", "aren't": "不是", "wasn't": "不是",
        "weren't": "不是", "haven't": "没有", "hasn't": "没有", "hadn't": "没有",
        "shouldn't": "不该", "mustn't": "不许", "i've": "我已", "we've": "我们已",
        "they've": "他们已", "you've": "你已", "i'll": "我将", "you'll": "你会",
        "he'll": "他会", "she'll": "她会", "we'll": "我们会", "they'll": "他们会",
        "i'd": "我会", "you'd": "你会", "he'd": "他会", "they'd": "他们会",
        "ain't": "不", "gotta": "得", "gonna": "将要", "wanna": "想要",
        "kinda": "有点", "sorta": "有点", "yeah": "是的", "yep": "对", "nope": "不",
        "okay": "好的", "ok": "好的", "hey": "嗨", "hi": "嗨", "hello": "你好",
        "'s": "的", "'re": "是", "'ve": "已", "'ll": "将", "'d": "会", "'m": "是", "n't": "不"
    ]

    // 不规则动词/过去分词/复数还原补充（NLTagger 之外的口语高频形）
    private static let irregularBase: [String: String] = [
        "went": "go", "gone": "go", "saw": "see", "seen": "see", "made": "make",
        "took": "take", "taken": "take", "got": "get", "gotten": "get", "came": "come",
        "knew": "know", "known": "know", "thought": "think", "said": "say",
        "told": "tell", "gave": "give", "given": "give", "found": "find",
        "left": "leave", "felt": "feel", "kept": "keep", "let": "let",
        "put": "put", "bought": "buy", "brought": "bring", "caught": "catch",
        "taught": "teach", "met": "meet", "ran": "run", "wrote": "write", "written": "write",
        "spoke": "speak", "spoken": "speak", "chose": "choose", "chosen": "choose",
        "began": "begin", "begun": "begin", "drank": "drink", "drunk": "drink",
        "ate": "eat", "eaten": "eat", "slept": "sleep", "stood": "stand", "understood": "understand",
        "men": "man", "women": "woman", "children": "child", "people": "人", "feet": "foot",
        "teeth": "tooth", "better": "好", "best": "最好", "worse": "更糟", "worst": "最糟"
    ]

    // 精编口语常用词表（key:value 每行多组，空格分隔）——覆盖日常对话高频词，取口语里最常用的短释义
    private static let curatedRaw = """
    the:这 a:一个 an:一个 and:和 or:或者 but:但是 of:的 to:到 in:在 on:在 at:在 for:为了 with:和 by:通过 from:从 as:作为
    is:是 are:是 was:是 were:是 be:是 been:曾是 being:是 am:是
    do:做 does:做 did:做 done:做过 have:有 has:有 had:有 having:有
    will:将 would:会 can:能 could:能 shall:将 should:应该 may:可以 might:可能 must:必须
    i:我 you:你 he:他 she:她 it:它 we:我们 they:他们 me:我 him:他 her:她 us:我们 them:他们
    my:我的 your:你的 his:他的 its:它的 our:我们的 their:他们的 mine:我的 yours:你的 hers:她的 ours:我们的 theirs:他们的
    this:这 that:那 these:这些 those:那些 what:什么 who:谁 whom:谁 whose:谁的 when:何时 where:哪里 which:哪个 how:怎样 why:为什么
    there:那里 here:这里 not:不 no:没有 yes:是 so:所以 if:如果 than:比 then:然后 just:刚刚 also:也 too:太 very:非常
    about:关于 into:进入 over:超过 up:上 out:出来 off:离开 down:下 all:全部 each:每个 only:只 some:一些 any:任何 more:更多
    now:现在 one:一个 two:二 three:三 four:四 five:五 six:六 seven:七 eight:八 nine:九 ten:十 first:第一 last:最后 next:下一个
    even:甚至 still:仍然 really:真的 always:总是 never:从不 sometimes:有时 often:经常 usually:通常 already:已经 yet:还
    good:好 morning:早上 afternoon:下午 evening:晚上 night:晚上 today:今天 tomorrow:明天 yesterday:昨天 week:周 month:月 year:年
    time:时间 day:日子 hour:小时 minute:分钟 second:秒 moment:片刻 way:方式 thing:事情 things:事情 people:人们 person:人 man:男人
    woman:女人 child:孩子 children:孩子 boy:男孩 girl:女孩 friend:朋友 family:家人 mother:妈妈 father:爸爸 mom:妈 dad:爸
    work:工作 job:工作 school:学校 home:家 house:房子 room:房间 place:地方 world:世界 life:生活 money:钱 food:食物 water:水
    coffee:咖啡 tea:茶 breakfast:早餐 lunch:午餐 dinner:晚餐 car:车 bus:公交 train:火车 plane:飞机 airport:机场 hotel:酒店
    station:车站 ticket:票 price:价格 money:钱 pay:付款 buy:买 sell:卖 shop:商店 store:商店 open:打开 close:关闭
    go:去 come:来 get:得到 make:做 take:拿 put:放 give:给 keep:保持 let:让 help:帮助 need:需要 want:想要 like:喜欢 love:爱
    know:知道 think:想 feel:感觉 see:看见 look:看 watch:观看 hear:听见 listen:听 say:说 tell:告诉 talk:交谈 speak:说话 speak:讲
    ask:问 answer:回答 call:打电话 send:发送 write:写 read:读 find:找到 understand:理解 remember:记得 forget:忘记 try:尝试 use:用
    change:改变 start:开始 stop:停止 finish:完成 begin:开始 end:结束 move:移动 turn:转 open:开 play:玩 walk:走 run:跑 sit:坐
    stand:站 wait:等 follow:跟随 show:展示 bring:带来 carry:携带 hold:握住 catch:接住 cut:切 eat:吃 drink:喝 sleep:睡觉 wake:醒
    live:住 stay:停留 leave:离开 arrive:到达 meet:见面 plan:计划 decide:决定 hope:希望 learn:学习 study:学习 teach:教
    important:重要 right:对 wrong:错 big:大 small:小 large:大 little:小 long:长 short:短 high:高 low:低 new:新 old:旧 young:年轻
    good:好 bad:坏 great:很棒 nice:不错 best:最好 better:更好 easy:容易 hard:困难 difficult:困难 fast:快 slow:慢 quick:迅速
    early:早 late:晚 happy:开心 sad:难过 angry:生气 tired:累 busy:忙 ready:准备好 sure:确定 true:真的 real:真实的 free:免费
    full:满 empty:空 hot:热 cold:冷 warm:温暖 same:相同 different:不同 other:其他 another:另一个 own:自己的 many:许多 much:很多
    few:很少 lot:许多 kind:种类 sort:种类 type:类型 thing:东西 stuff:东西 idea:主意 problem:问题 question:问题 reason:原因
    result:结果 example:例子 part:部分 side:边 end:末尾 line:线 word:单词 sentence:句子 meaning:意思 language:语言 english:英语
    chinese:中文 name:名字 number:数字 letter:信 color:颜色 size:尺寸 shape:形状 form:形式 group:组 team:团队 company:公司
    business:生意 office:办公室 meeting:会议 project:项目 report:报告 email:邮件 message:信息 phone:手机 computer:电脑
    book:书 page:页 paper:纸 pen:笔 key:钥匙 door:门 window:窗 table:桌子 chair:椅子 bed:床 bag:包 money:钱 card:卡 cash:现金
    bank:银行 hospital:医院 doctor:医生 health:健康 body:身体 hand:手 head:头 eye:眼睛 ear:耳朵 face:脸 heart:心 foot:脚
    weather:天气 rain:雨 snow:雪 sun:太阳 wind:风 sky:天空 air:空气 light:光 dark:暗 clean:干净 dirty:脏 beautiful:漂亮
    prefer:更喜欢 enjoy:享受 mind:介意 matter:要紧 happen:发生 seem:似乎 appear:出现 become:变成 remain:保持 grow:增长 fall:落下
    rise:上升 increase:增加 reduce:减少 improve:提高 develop:发展 create:创造 build:建造 design:设计 provide:提供 offer:提供
    include:包括 contain:包含 involve:涉及 allow:允许 permit:允许 prevent:阻止 avoid:避免 encourage:鼓励 suggest:建议 recommend:推荐
    agree:同意 disagree:不同意 accept:接受 refuse:拒绝 receive:收到 return:返回 borrow:借入 lend:借出 share:分享 spend:花费 cost:花费
    save:节省 waste:浪费 earn:赚 win:赢 lose:输 miss:错过 pass:通过 fail:失败 succeed:成功 manage:设法 deal:处理 handle:处理
    care:关心 worry:担心 thank:感谢 welcome:欢迎 sorry:抱歉 excuse:原谅 please:请 pardon:原谅 greet:问候 introduce:介绍
    meeting:会面 conversation:对话 discussion:讨论 advice:建议 suggestion:建议 opinion:看法 choice:选择 decision:决定
    chance:机会 opportunity:机会 experience:经历 mistake:错误 problem:难题 trouble:麻烦 trouble:困扰 success:成功 failure:失败
    interest:兴趣 interested:感兴趣 interesting:有趣 funny:好笑 special:特别 popular:流行 famous:出名 serious:认真 main:主要
    possible:可能 impossible:不可能 available:有空 necessary:必要 useful:有用 helpful:有帮助 similar:相似 certain:肯定
    almost:几乎 nearly:几乎 quite:相当 pretty:相当 rather:相当 enough:足够 least:最少 most:大多数 few:几个 several:几个
    both:两者都 neither:两者都不 either:任一 nobody:没人 somebody:某人 anybody:任何人 everyone:每个人 somebody:有人 something:某事
    nothing:没有事 anything:任何事 everything:一切 everywhere:到处 somewhere:某处 anywhere:任何地方 nowhere:无处
    myself:我自己 yourself:你自己 himself:他自己 herself:她自己 ourselves:我们自己 themselves:他们自己
    during:期间 before:之前 after:之后 until:直到 since:自从 between:之间 among:之中 behind:后面 front:前面 inside:里面 outside:外面
    near:附近 beside:旁边 around:周围 across:穿过 along:沿着 through:通过 above:上方 below:下方 under:下面 toward:朝向 towards:朝向
    except:除了 besides:除了以外 against:反对 despite:尽管 unless:除非 although:虽然 though:虽然 because:因为 therefore:所以
    however:然而 anyway:不管怎样 besides:此外 otherwise:否则 instead:反而 meanwhile:同时 altogether:总共 together:一起 alone:独自
    maybe:也许 perhaps:也许 probably:很可能 certainly:当然 definitely:肯定 absolutely:绝对 exactly:确切地 especially:尤其
    simply:简单地 clearly:清楚地 obviously:明显地 generally:通常 basically:基本上 actually:其实 finally:终于 suddenly:突然
    immediately:立刻 soon:很快 later:稍后 recently:最近 previously:之前 currently:目前 recently:近来 today:今日 tonight:今晚
    morning:上午 afternoon:下午 evening:傍晚 weekend:周末 holiday:假期 vacation:假期 trip:旅行 journey:旅程 travel:旅行
    customer:顾客 guest:客人 visitor:客人 passenger:乘客 driver:司机 worker:工人 manager:经理 boss:老板 colleague:同事
    service:服务 order:订单 reserve:预订 book:预订 cancel:取消 confirm:确认 check:检查 change:更换 exchange:换 refund:退款
    deliver:递送 package:包裹 address:地址 location:位置 map:地图 direction:方向 distance:距离 traffic:交通 flight:航班
    passport:护照 luggage:行李 suitcase:行李箱 bag:行李 bill:账单 receipt:收据 menu:菜单 taste:尝 delicious:好吃 sweet:甜
    sorry:对不起 thanks:谢谢 thank:谢谢 goodbye:再见 bye:再见 please:请 welcome:不客气 congrats:恭喜 congratulations:恭喜
    hello:你好 hi:嗨 morning:早 night:晚安 goodbye:再见 yes:对 yeah:对 sure:当然 fine:好的 alright:好 well:好
    per:每 via:经由 per:每 vs:对比 etc:等等 ie:即 eg:例如 okay:好 hmm:嗯 uh:呃 ah:啊 oh:哦 wow:哇
    somebody:某人 someone:某人 somebody:有人 everyone:大家 everybody:大家 nobody:无人 no:不 nor:也不 none:一个也没有
    whose:谁的 whatever:无论什么 whoever:无论谁 wherever:无论哪里 whenever:无论何时 however:无论如何
    am:在 pm:下午 am:上午 ok:好 okay:好的
    """

    private static let curated: [String: String] = {
        var dict: [String: String] = [:]
        for token in curatedRaw.split(whereSeparator: { $0.isWhitespace }) {
            let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 { dict[parts[0].lowercased()] = parts[1] }
        }
        return dict
    }()

    public static var curatedPhraseCount: Int { explicitPhrases.count }

    private static let explicitPhrases: [String: String] = [
        "good morning": "早上好", "good afternoon": "下午好", "good evening": "晚上好", "good night": "晚安",
        "thank you": "谢谢你", "thank you very much": "非常感谢", "thanks a lot": "多谢", "thank goodness": "谢天谢地",
        "you are welcome": "不客气", "you're welcome": "不客气", "no problem": "没问题", "never mind": "没关系", "it doesn't matter": "没关系",
        "excuse me": "不好意思", "pardon me": "请再说一遍", "i'm sorry": "对不起", "i am sorry": "对不起",
        "how are you": "你好吗", "how is it going": "最近怎么样", "how's it going": "最近怎么样", "how are things": "近况如何",
        "nice to meet you": "很高兴认识你", "see you later": "回头见", "see you soon": "很快再见", "see you tomorrow": "明天见",
        "of course": "当然", "sure thing": "没问题", "by the way": "顺便说一下", "in fact": "事实上", "as a matter of fact": "事实上",
        "a lot of": "很多", "lots of": "许多", "a few": "一些", "a little": "一点", "a bit": "一点", "kind of": "有点儿", "sort of": "有点儿",
        "in the morning": "在早上", "in the afternoon": "在下午", "in the evening": "在晚上", "at night": "在晚上",
        "on time": "准时", "in time": "及时", "right now": "现在立刻", "at the moment": "此刻", "for a while": "一会儿",
        "look forward to": "期待", "looking forward to": "期待", "give up": "放弃", "give in": "让步", "take care": "保重", "take care of": "照顾",
        "look at": "看", "look for": "寻找", "look after": "照顾", "look up": "查找", "pick up": "捡起/接人", "wake up": "醒来", "get up": "起床",
        "get on": "上车", "get off": "下车", "get in": "进来", "get out": "出去", "go on": "继续", "go out": "出去", "go back": "回去", "come back": "回来",
        "come on": "快点", "come in": "进来", "come up": "出现", "hold on": "稍等", "hold up": "举起", "put on": "穿上", "put off": "推迟",
        "turn on": "打开", "turn off": "关掉", "turn up": "调大", "turn down": "调小", "take off": "脱下/起飞", "take on": "承担",
        "work out": "解决/锻炼", "figure out": "弄明白", "find out": "查明", "point out": "指出", "carry out": "执行",
        "talk about": "谈论", "think about": "考虑", "worry about": "担心", "care about": "关心", "hear about": "听说", "hear from": "收到来信",
        "listen to": "听", "belong to": "属于", "happen to": "碰巧", "pay attention to": "注意", "pay for": "为…付款", "wait for": "等待",
        "deal with": "处理", "cope with": "应对", "put up with": "忍受", "get along with": "与…相处",
        "in order to": "为了", "so that": "以便", "as soon as": "一…就", "as long as": "只要", "as well": "也", "as well as": "以及",
        "even though": "尽管", "even if": "即使", "in case": "以防", "at least": "至少", "at most": "最多", "at first": "起初", "at last": "终于",
        "for example": "例如", "for instance": "例如", "such as": "比如", "in general": "一般来说", "in particular": "尤其", "on purpose": "故意",
        "make sense": "说得通", "make sure": "确保", "make a decision": "做决定", "make progress": "取得进步", "make friends": "交朋友",
        "have fun": "玩得开心", "have a good time": "玩得愉快", "take place": "发生", "take advantage of": "利用",
        "a little bit": "一点点", "right away": "马上", "all right": "好的", "all the time": "一直", "all of a sudden": "突然",
        "no matter": "无论", "no way": "没门儿", "you know": "你知道", "i mean": "我的意思是", "i think": "我觉得", "i don't know": "我不知道"
    ]

    // 预计算词形还原缓存（避免 NLTagger 在每次 SwiftUI body 求值时反复运行）
    private static let lemmaCache = OSAllocatedUnfairLock(initialState: [String: String]())

    private static func cachedLemma(_ word: String) -> String {
        if let l = lemmaCache.withLock({ $0[word] }) { return l }
        let l = SystemDictionary.lemma(of: word)
        lemmaCache.withLock { cache in
            if cache.count >= 2000 { cache.removeAll(keepingCapacity: true) }
            cache[word] = l
        }
        return l
    }

    private static func cleanToken(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r.,!?;:\"'()[]{}<>…—–-"))
    }

    private static func truncateClean(_ zh: String) -> String {
        let seg = zh.components(separatedBy: CharacterSet(charactersIn: "，；、;/"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && containsChinese($0) } ?? zh
        let noParen = seg.replacingOccurrences(of: "（[^（）]*）", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ·:：，。"))
        guard containsChinese(noParen) else { return "" }
        return noParen.count <= 6 ? noParen : String(noParen.prefix(6))
    }

    private static func containsChinese(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func ankiShort(_ deck: Deck, _ token: String) -> String {
        let r = WordResolver.resolve(deck, token)
        guard let e = r.e else { return "" }
        return truncateClean(WordResolver.zhShort(e))
    }

    /// 从系统词典结构化条目中提取干净的短中文义（去掉英文词性标签、拼音、括号注释）
    private static func cleanSystemGloss(_ entry: FormattedDictionaryEntry) -> String {
        var candidates: [String] = []
        for sense in entry.senses {
            let sources = [sense.coreMeaning] + sense.subMeanings.map { $0.meaning }
            for raw in sources {
                for part in raw.components(separatedBy: CharacterSet(charactersIn: "；;，")) {
                    // 去掉括号里的英文/说明
                    var p = part.replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression)
                    p = p.replacingOccurrences(of: "（[^）]*）", with: "", options: .regularExpression)
                    // 去掉拉丁字母与数字（音标、英文词性、拼音）以及尖括号内容
                    p = p.replacingOccurrences(of: "‹[^›]*›", with: "", options: .regularExpression)
                    p = p.replacingOccurrences(of: "[A-Za-z0-9/]+", with: "", options: .regularExpression)
                    p = p.trimmingCharacters(in: CharacterSet(charactersIn: " \t:：·、。；,-—"))
                    // 仅保留纯中文片段（避免残留拼音声调字符如 ā á ǎ）
                    let scalars = p.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }
                    let pure = String(String.UnicodeScalarView(scalars))
                    if (1...5).contains(pure.count) { candidates.append(pure) }
                }
            }
            if !candidates.isEmpty { break }
        }
        // 优先 2~4 字的最自然短义
        if let best = candidates.first(where: { (2...4).contains($0.count) }) { return best }
        return candidates.first ?? ""
    }

    private static func systemShortGloss(_ term: String) -> String {
        guard let entry = SystemDictionary.formattedEntry(for: term) else { return "" }
        return cleanSystemGloss(entry)
    }

    /// 单词短释义（缓存版；用于字幕词下中文、全文阅读器、精讲词义参考）
    public static func shortGloss(deck: Deck, token: String) -> String {
        let n = cleanToken(token)
        if n.isEmpty { return " " }
        if let cached = cache.withLock({ $0[n] }) { return cached.isEmpty ? "" : cached }

        var result = lookupUncached(deck: deck, n: n, original: token)
        if result.count > 7 { result = String(result.prefix(7)) }
        cache.withLock { c in
            if c.count >= 5000 { c.removeAll(keepingCapacity: true) }
            c[n] = result.isEmpty ? "" : result
        }
        return result
    }

    private static func lookupUncached(deck: Deck, n: String, original: String) -> String {
        // 0. 缩略词
        if let c = contractions[n], !c.isEmpty { return c }
        // 1. 精编口语词表
        if let c = curated[n] { return c }
        // 2. Anki 内置词库
        let anki = ankiShort(deck, n)
        if !anki.isEmpty { return anki }
        // 3. 扩展内置词条（snapper 词表）
        if let g = SupplementalLexicon.gloss(for: n) {
            let t = truncateClean(g.zh)
            if !t.isEmpty { return t }
        }
        // 4. 不规则变化表 + 词形还原后重查（curated / anki / 扩展）
        if let base = irregularBase[n] {
            if let c = curated[base] { return c }
            let bG = ankiShort(deck, base)
            if !bG.isEmpty { return bG }
            if containsChinese(base) { return base }
        }
        let lemma = cachedLemma(n)
        if lemma != n && !lemma.isEmpty {
            if let c = curated[lemma] { return c }
            let la = ankiShort(deck, lemma)
            if !la.isEmpty { return la }
            if let g = SupplementalLexicon.gloss(for: lemma) {
                let t = truncateClean(g.zh)
                if !t.isEmpty { return t }
            }
        }
        // 常见后缀派生补充尝试（-ly/-ness/-tion/-ing/-ed/-s/-es）
        for cand in derivationalCandidates(n) where cand != n {
            if let c = curated[cand] { return c }
            let ca = ankiShort(deck, cand)
            if !ca.isEmpty { return ca }
        }
        // 5. macOS 系统词典兜底（原文或词形还原形）
        let sys = systemShortGloss(n)
        if !sys.isEmpty { return sys }
        if lemma != n {
            let sysL = systemShortGloss(lemma)
            if !sysL.isEmpty { return sysL }
        }
        return ""
    }

    private static func derivationalCandidates(_ n: String) -> [String] {
        var out: [String] = []
        if n.count > 4, n.hasSuffix("ly") { out.append(String(n.dropLast(2))) }
        if n.count > 5, n.hasSuffix("ness") { out.append(String(n.dropLast(4))) }
        if n.count > 5, n.hasSuffix("tion") { out.append(String(n.dropLast(3))) }
        if n.count > 4, n.hasSuffix("ies") { out.append(String(n.dropLast(3)) + "y") }
        if n.count > 4, n.hasSuffix("ing") {
            let stem = String(n.dropLast(3))
            out.append(stem)
            out.append(stem + "e")
            if stem.count >= 2, stem.last == stem.dropLast().last { out.append(String(stem.dropLast())) }
        }
        if n.count > 3, n.hasSuffix("ed") {
            let stem = String(n.dropLast(2))
            out.append(stem)
            out.append(stem + "e")
            if stem.count >= 2, stem.last == stem.dropLast().last { out.append(String(stem.dropLast())) }
        }
        if n.count > 3, n.hasSuffix("s"), !n.hasSuffix("ss") { out.append(String(n.dropLast())) }
        return out
    }

    /// 结合句内上下文的微调（处理 like/that/'s/well/just 等高频多义词）
    public static func contextualGloss(deck: Deck, tokens: [String], index: Int) -> String {
        guard index >= 0, index < tokens.count else { return "" }
        let n = cleanToken(tokens[index])
        let prev = index > 0 ? cleanToken(tokens[index - 1]) : ""
        let next = index + 1 < tokens.count ? cleanToken(tokens[index + 1]) : ""

        switch n {
        case "that":
            // that is / that was 或引导从句时的精简提示；指代时「那」
            if ["is", "was"].contains(next) { return "那" }
            return "那"
        case "like":
            if ["be", "am", "is", "are", "was", "were", "look", "sound", "feel"].contains(prev) { return "像" }
            if ["a", "the", "this", "my", "his", "her"].contains(next) && prev != "would" { return "像" }
            if prev == "would" { return "想要" }
        case "well":
            if ["be", "am", "is", "are", "was", "were", "feel", "get", "got"].contains(prev) { return "身体好" }
        case "right":
            if prev == "all" { return "好" }
        case "good":
            break
        case "to":
            // 不定式 to + 动词原形
            if !next.isEmpty, let tag = lexicalTag(of: next), tag == .verb { return "不定式" }
        default:
            break
        }
        // 's 归属：紧跟代词多为 is 缩略，紧跟名词多为所有格「的」
        if n == "'s" || tokens[index].lowercased() == "'s" {
            return ["it", "he", "she", "that", "this", "what", "who", "here", "there"].contains(prev) ? "是" : "的"
        }
        // 大写专名兜底（句中非句首大写且词库查不到）
        let base = shortGloss(deck: deck, token: tokens[index])
        if base.isEmpty {
            let trimmed = tokens[index].trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"'()"))
            if index > 0, let f = trimmed.first, f.isUppercase {
                return "专名"
            }
        }
        return base
    }

    private static func lexicalTag(of word: String) -> NLTag? {
        guard word.range(of: "^[a-zA-Z]+$", options: .regularExpression) != nil else { return nil }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = word
        tagger.setLanguage(.english, range: word.startIndex..<word.endIndex)
        return tagger.tag(at: word.startIndex, unit: .word, scheme: .lexicalClass).0
    }

    /// 短语整体释义：优先精编固定搭配 → macOS 系统词典整短语词条（如 good morning→早上好）→ 各词短义拼接。
    /// 无任何可释义成分时返回空串（保持与旧行为兼容，供测试与兜底判断）。
    public static func phraseGloss(deck: Deck, text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let key = clean.lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        if let p = phraseCache.withLock({ $0[key] }) { return p }

        var result = ""
        if let hit = explicitPhrases[key] {
            result = hit
        } else {
            let tokens = clean.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            if tokens.count >= 2 {
                // 尝试系统词典整短语释义（如 greetings / idioms）
                if let entry = SystemDictionary.formattedEntry(for: key) {
                    let sys = cleanSystemGloss(entry)
                    if !sys.isEmpty { result = sys }
                }
            }
            if result.isEmpty {
                var zs: [String] = []
                for t in tokens {
                    let g = shortGloss(deck: deck, token: t)
                    if !g.isEmpty, g != " " { zs.append(g) }
                }
                if !zs.isEmpty {
                    result = zs.joined(separator: " · ")
                }
            }
        }
        phraseCache.withLock { c in
            if c.count >= 2000 { c.removeAll(keepingCapacity: true) }
            c[key] = result
        }
        return result
    }

    /// 句内固定搭配区间提示：返回 `词下标 -> 整组中文`，供意群对照展示与提示引用
    public static func matchedPhrases(in tokens: [String]) -> [(range: ClosedRange<Int>, text: String, zh: String)] {
        let clean = tokens.map { cleanToken($0) }
        var found: [(ClosedRange<Int>, String, String)] = []
        var occupied = Set<Int>()
        // 长短语优先
        let sortedPhrases = explicitPhrases.keys.sorted { $0.count > $1.count }
        for phrase in sortedPhrases {
            let parts = phrase.components(separatedBy: " ").map { cleanToken($0) }
            guard parts.count >= 2, clean.count >= parts.count else { continue }
            let hi = clean.count - parts.count
            for start in 0...hi where start <= (clean.count - parts.count) {
                if occupied.contains(start) { continue }
                let slice = Array(clean[start..<(start + parts.count)])
                if slice == parts {
                    let end = start + parts.count - 1
                    if (start...end).allSatisfy({ !occupied.contains($0) }) {
                        for i in start...end { occupied.insert(i) }
                        let surface = tokens[start...end].joined(separator: " ")
                        found.append((start...end, surface, explicitPhrases[phrase]!))
                        break
                    }
                }
            }
        }
        return found.sorted { $0.0.lowerBound < $1.0.lowerBound }
    }
}
