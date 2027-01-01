import XCTest
@testable import ShadowCore

final class YoudaoDictionaryTests: XCTestCase {

    func testRequestURLEscapesQuery() throws {
        let url = try XCTUnwrap(YoudaoJSONParser.requestURL(for: "education"))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "dict.youdao.com")
        XCTAssertEqual(components.path, "/jsonapi")
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "q" })?.value, "education")
        XCTAssertEqual(components.queryItems?.count, 1)
    }

    func testParseEnglishYoudaoJSON() throws {
        let json = """
        {
          "ec": {
            "word": [
              {
                "usphone": "ˌedʒuˈkeʃən",
                "ukphone": "ˌedjuːˈkeɪʃn",
                "trs": [
                  {"tr": [{"l": {"i": ["教育，教学"]}}]},
                  {"tr": [{"l": {"pos": "n.", "i": ["教育学"]}}]},
                  {"tr": [{"l": {"i": ["教育，教学"]}}]}
                ]
              }
            ]
          },
          "phrs": {
            "phrs": [
              {"phr": {"headword": {"l": {"i": "higher education"}}, "trs": [{"tr": {"l": {"i": "高等教育"}}}]}},
              {"phr": {"headword": {"l": {"i": "education system"}}, "trs": [{"tr": {"l": {"i": "教育制度"}}}]}}
            ]
          },
          "blng_sents_part": {
            "sentence-pair": [
              {"sentence": "She received a good education.", "sentence-translation": "她受过良好的教育。"},
              {"sentence": "Education changes lives.", "sentence-translation": "教育改变人生。"}
            ]
          },
          "rel_word": {
            "rels": [
              {"rel": {"pos": "n.", "words": [{"word": "educator", "tran": "教育者"}, {"word": "educate", "tran": "教育"}]}}
            ]
          }
        }
        """
        let detail = try XCTUnwrap(YoudaoJSONParser.parseEnglish(Data(json.utf8), word: "education"))
        XCTAssertEqual(detail.word, "education")
        XCTAssertEqual(detail.phoneticUS, "ˌedʒuˈkeʃən")
        XCTAssertEqual(detail.phoneticUK, "ˌedjuːˈkeɪʃn")
        XCTAssertEqual(detail.primaryTranslationZH, "教育，教学")
        XCTAssertEqual(detail.definitions.map(\.text), ["教育，教学", "教育学"])
        XCTAssertEqual(detail.definitions.last?.pos, "n.")
        XCTAssertEqual(detail.collocations.count, 2)
        XCTAssertEqual(detail.collocations.first?.phrase, "higher education")
        XCTAssertEqual(detail.collocations.first?.translation, "高等教育")
        XCTAssertEqual(detail.examples.count, 2)
        XCTAssertEqual(detail.examples.first?.en, "She received a good education.")
        XCTAssertEqual(detail.examples.first?.zh, "她受过良好的教育。")
        XCTAssertEqual(detail.cognates.first?.word, "educator")
        XCTAssertEqual(detail.cognates.first?.translation, "教育者")
        XCTAssertEqual(detail.activeSources, ["有道"])
    }

    func testParseEmptyOrMalformedJSONReturnsNil() {
        XCTAssertNil(YoudaoJSONParser.parseEnglish(Data("not json".utf8), word: "x"))
        XCTAssertNil(YoudaoJSONParser.parseEnglish(Data("{}".utf8), word: "x"))
        let empty = #"{"ec":{"word":[{"trs":[]}]}}"#
        XCTAssertNil(YoudaoJSONParser.parseEnglish(Data(empty.utf8), word: "x"))
    }

    func testParseYoudaoDefinitionsBreakLinesAndSupplementalSections() throws {
        let json = """
        {
          "ec": {
            "word": [
              {
                "usphone": "ˈæpl",
                "ukphone": "ˈæpl",
                "wfs": [{"wf": {"name": "复数", "value": "apples"}}],
                "trs": [
                  {"tr": [{"l": {"i": ["n. 苹果；苹果树；苹果公司"]}}]}
                ]
              }
            ]
          },
          "ee": {
            "word": {"trs": [{"pos": "n.", "tr": [{"l": {"i": "fruit with red or yellow or green skin"}}, {"l": {"i": "a company that produces computers"}}]}]}
          },
          "syno": {
            "synos": [{"syno": {"pos": "n.", "ws": [{"w": "fruit"}, {"w": "orchard fruit"}], "tran": "苹果"}}]
          },
          "etym": {
            "etyms": {"zh": [{"source": "童理民", "value": "古英语 æppel", "desc": "苹果"}]}
          },
          "expand_ec": {
            "word": [
              {"transList": [{"content": {"sents": [
                {"sentOrig": "She ate an <b>apple</b>.", "sentTrans": "她吃了一个苹果。", "source": "《牛津词典》"}
              ]}}]}
            ]
          },
          "rel_word": {
            "rels": [{"rel": {"pos": "adj.", "words": [{"word": "applesauce", "tran": "苹果酱"}]}}]
          }
        }
        """
        let detail = try XCTUnwrap(YoudaoJSONParser.parseEnglish(Data(json.utf8), word: "apple"))
        XCTAssertEqual(detail.definitions.map(\.text), ["苹果", "苹果树", "苹果公司"])
        XCTAssertTrue(detail.definitions.allSatisfy { $0.pos == "n." })
        XCTAssertEqual(detail.primaryTranslationZH, "苹果")
        XCTAssertEqual(detail.englishDefinitions.count, 2)
        XCTAssertEqual(detail.englishDefinitions.first?.pos, "n.")
        XCTAssertEqual(detail.englishDefinitions.first?.text, "fruit with red or yellow or green skin")
        XCTAssertEqual(detail.wordForms, [YoudaoWordDetail.WordForm(name: "复数", value: "apples")])
        XCTAssertEqual(detail.synonyms.first?.words, ["fruit", "orchard fruit"])
        XCTAssertEqual(detail.synonyms.first?.translation, "苹果")
        XCTAssertEqual(detail.etymologies.first?.source, "童理民")
        XCTAssertTrue(detail.etymologies.first?.text.contains("古英语 æppel") == true)
        XCTAssertEqual(detail.examples.first?.en, "She ate an apple.")
        XCTAssertEqual(detail.examples.first?.source, "《牛津词典》")
        XCTAssertEqual(detail.cognates.first?.word, "applesauce")
    }
}
