import Testing
@testable import OribarCore

@Suite("PinyinEngine")
struct PinyinEngineTests {
    let engine = PinyinEngine()

    @Test func fullPinyinAndInitialsMatching() throws {
        let target = "网易云音乐"

        let fullMatch = try #require(engine.match(query: "wangyiyun", in: target))
        #expect(fullMatch.kind == .fullPinyin)
        let firstRange = try #require(fullMatch.matchRanges.first?.stringRange(in: target))
        #expect(String(target[firstRange]) == "网易云")

        let initialsMatch = try #require(engine.match(query: "wyy", in: target))
        #expect(initialsMatch.kind == .pinyinInitials)
        let initialsRange = try #require(initialsMatch.matchRanges.first?.stringRange(in: target))
        #expect(String(target[initialsRange]) == "网易云")

        let bwlMatch = try #require(engine.match(query: "bwl", in: "备忘录"))
        #expect(bwlMatch.kind == .pinyinInitials)
        #expect(engine.fullPinyin(of: "备忘录") == "beiwanglu")
        #expect(engine.initials(of: "备忘录") == "bwl")
    }

    @Test func toneStrippingAndUmlautNormalization() throws {
        #expect(engine.stripTones("wǎngyì") == "wangyi")
        #expect(engine.stripTones("lǜsè") == "lvse")
        #expect(engine.stripTones("uǒ") == "uo")
        #expect(engine.stripTones("guó") == "guo")
        #expect(engine.stripTones("yuán") == "yuan")
        #expect(engine.stripTones("suǒ") == "suo")
        #expect(engine.stripTones("nüè") == "nve")
        #expect(engine.stripTones("lu\u{0308}\u{030C}") == "lv")

        #expect(engine.fullPinyin(of: "中国") == "zhongguo")
        #expect(engine.fullPinyin(of: "锁屏") == "suoping")
        #expect(engine.fullPinyin(of: "美元") == "meiyuan")

        #expect(engine.match(query: "zhongguo", in: "中国")?.kind == .fullPinyin)
        #expect(engine.match(query: "suoping", in: "锁屏")?.kind == .fullPinyin)
        #expect(engine.match(query: "meiyuan", in: "美元")?.kind == .fullPinyin)

        let matchV = try #require(engine.match(query: "lvse", in: "绿色渐变"))
        #expect(matchV.kind == .fullPinyin)
        let matchU = try #require(engine.match(query: "luse", in: "绿色渐变"))
        #expect(matchU.kind == .fullPinyin)
    }

    @Test func polyphoneMatchingAcrossReadings() {
        // 重庆 -> Chong / Zhong
        #expect(engine.match(query: "cq", in: "重庆市") != nil)
        #expect(engine.match(query: "zq", in: "重庆市") != nil)
        #expect(engine.match(query: "chongqing", in: "重庆市") != nil)

        // 银行 -> Hang / Xing
        #expect(engine.match(query: "yh", in: "招商银行") != nil)
        #expect(engine.match(query: "yx", in: "招商银行") != nil)

        // 音乐 -> Yue / Le
        #expect(engine.match(query: "yl", in: "音乐") != nil)
        #expect(engine.match(query: "yy", in: "音乐") != nil)
        #expect(engine.match(query: "yinle", in: "音乐") != nil)
    }

    @Test func mixedAndEnglishAcronymMatching() throws {
        let mixed = try #require(engine.match(query: "网易y", in: "网易云音乐"))
        #expect(mixed.kind == .mixedPinyin)

        let nm = try #require(engine.match(query: "nm", in: "NeteaseMusic"))
        #expect(nm.kind == .acronym)

        let vsc = try #require(engine.match(query: "vsc", in: "Visual Studio Code"))
        #expect(vsc.kind == .acronym)

        let literal = try #require(engine.match(query: "saf", in: "Safari"))
        #expect(literal.kind == .prefix)
    }

    @Test func highlightRangesStayWithinValidBounds() throws {
        let target = "养乐多睡觉.jpg"
        let match = try #require(engine.match(query: "yldsj", in: target))
        let range = try #require(match.matchRanges.first?.stringRange(in: target))
        #expect(String(target[range]) == "养乐多睡觉")
    }
}
