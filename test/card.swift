var failed = 0
func check(_ fine: Bool, _ what: String) { print(fine ? "ok   " : "FAIL ", what); failed += fine ? 0 : 1 }
func shown(_ words: String) -> String {
    guard let made = try? AttributedString(markdown: tame(words), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return words }
    return String(made.characters)
}

check(pieces("@minsu 가 검토 중\n@channel 공지") == [.line("@minsu 가 검토 중"), .line("@channel 공지")], "a line that starts with @ is printed in an ordinary card")
check(pieces("## 지난 대화\n@me|12:30|안녕\n@j|12:30|Hello.\t안녕하세요.") == [.title("지난 대화"), .turn(mine: true, time: "12:30", said: ["안녕"]), .turn(mine: false, time: "12:30", said: ["Hello.", "안녕하세요."])], "history lines become turns")
check(pieces("## 지난 대화\n@j|12:30|Hello.\t안녕.\n@p|12:30|- a\u{2424}| b |") == [.title("지난 대화"), .turn(mine: false, time: "12:30", said: ["Hello.", "안녕."], panel: "- a\n| b |")], "what a reply showed stays in its bubble, lines and all")
check(pieces("> quoted\n- a\n  - b") == [.quote("quoted"), .line("·  a"), .line("  ·  b")], "quotes and nested lists keep their shape")
check(pieces("## 지난 대화\n@broken line") == [.title("지난 대화"), .line("@broken line")], "a malformed history line is printed, not dropped")
check(pieces("## 지난 대화\n@me|12:30|a|b") == [.title("지난 대화"), .turn(mine: true, time: "12:30", said: ["a|b"])], "a bar inside the words stays in the words")
check(pieces("| 일 | 담당 | 상태 |\n|---|---|---|\n| 결제 || 정상 |\n| 배포 | 민수 |") == [.row(["일", "담당", "상태"]), .row(["결제", "", "정상"]), .row(["배포", "민수", ""])], "empty and missing cells keep their columns")
check(pieces("```python\n# not a title\n    indented = True\n@dataclass\n```\n# Title") == [.code("# not a title"), .code("    indented = True"), .code("@dataclass"), .title("Title")], "a fenced block keeps its lines as written")
check(pieces("#hashtag\n- one") == [.line("#hashtag"), .line("·  one")], "a hash without a space is not a title")
check(pieces("  \n\n") == [], "blank text has no pieces")
check(shown("__init__.py and a*b*c and 2*3") == "__init__.py and a*b*c and 2*3", "code-like names keep their marks: " + shown("__init__.py and a*b*c and 2*3"))
check(shown("**중요**합니다 and `a__b`") == "중요합니다 and a__b", "bold and code spans still work: " + shown("**중요**합니다 and `a__b`"))
exit(failed == 0 ? 0 : 1)
