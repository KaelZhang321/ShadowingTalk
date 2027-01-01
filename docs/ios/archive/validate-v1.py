"""Focused static checks only; does not start a browser, server or microphone."""

from html.parser import HTMLParser
from pathlib import Path
import re
import subprocess

root = Path(__file__).parent
html = (root / "index.html").read_text()


class Document(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []
        self.ids = set()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            assert attrs["id"] not in self.ids, f"duplicate id: {attrs['id']}"
            self.ids.add(attrs["id"])
        if tag not in {
            "area",
            "base",
            "br",
            "col",
            "embed",
            "hr",
            "img",
            "input",
            "link",
            "meta",
            "param",
            "source",
            "track",
            "wbr",
        }:
            self.stack.append(tag)
        for key in ("src", "href"):
            assert not attrs.get(key, "").startswith(("http:", "https:", "//")), (
                "external asset"
            )

    def handle_endtag(self, tag):
        assert self.stack and self.stack.pop() == tag, f"unbalanced: {tag}"


doc = Document()
doc.feed(html)
assert not doc.stack, doc.stack
print("PASS: static HTML nesting, unique ids, no external assets")
cloud_html = (root / "cloud.html").read_text()
cloud_doc = Document()
cloud_doc.feed(cloud_html)
assert not cloud_doc.stack
cloud_script = re.search(r"<script>([\s\S]*?)</script>", cloud_html).group(1)
cloud_result = subprocess.run(
    ["node", "--check", "-"], input=cloud_script, text=True, capture_output=True
)
assert cloud_result.returncode == 0, cloud_result.stderr
assert not re.search(
    r"\b(fetch|XMLHttpRequest|AudioContext|MediaRecorder|getUserMedia)\b", cloud_script
)
print(
    "PASS: cloud.html static HTML, JavaScript syntax, no external assets or media/network APIs"
)
script = re.search(r"<script>([\s\S]*?)</script>", html).group(1)
result = subprocess.run(
    ["node", "--check", "-"], input=script, text=True, capture_output=True
)
assert result.returncode == 0, result.stderr
print("PASS: node --check - (inline JavaScript)")
assert not re.search(
    r"\b(fetch|XMLHttpRequest|AudioContext|MediaRecorder|getUserMedia)\b", script
)
print("PASS: no network/audio/microphone APIs")
assert re.search(r"\.segmented button\{[^}]*min-height:44px", html)
assert "env(safe-area-inset-bottom)" in html
assert "prefers-reduced-motion:reduce" in html
assert 'aria-modal="true"' in script and "setAttribute('inert'" in script
print("PASS: 44px segmented controls, safe-area, reduced motion, modal semantics")

# Exercise actual action functions in a stubbed DOM; this is not a browser test.
stub = """
const assert = require('node:assert/strict');
const fake = {innerHTML:'',classList:{toggle(){}},querySelector(){return {focus(){}}},
 setAttribute(){},removeAttribute(){},focus(){},textContent:'',isConnected:false};
global.document={activeElement:null,getElementById(){return fake},querySelector(){return fake},
 querySelectorAll(){return []},addEventListener(){}};
global.setTimeout=()=>0;global.clearTimeout=()=>{};
"""
tests = """
render=()=>{};renderSheet=()=>{};toast=()=>{};
state.reviewQueue=['word','phrase','sentence'];state.reviewDone=0;state.reviewAgain=0;
actions.rate('hard');assert.deepEqual(state.reviewQueue,['phrase','sentence','word']);
actions.rate('again');assert.deepEqual(state.reviewQueue,['sentence','word','phrase']);
assert.equal(state.reviewAgain,2);
actions.rate('good');actions.rate('good');actions.rate('good');assert.equal(state.reviewEnd,true);
state.track='seven';state.step=1;state.lap=0;advance();assert.equal(state.step,1);
advance();assert.equal(state.step,2);assert.equal(state.lap,0);
state.step=4;advance();advance();assert.equal(state.step,4);advance();assert.equal(state.step,5);
state.track='ls';state.stage=1;state.zhReady=false;state.zhEarly=false;state.playing=false;
actions.play();assert.equal(state.playing,false);actions.zhEarly();actions.play();assert.equal(state.playing,true);
state.stage=3;const before=state.lsRounds;actions.drill();assert.equal(state.lsRounds,before);
state.stage=4;state.lsRounds=0;advance();assert.equal(state.lsRounds,1);
state.track='seven';state.step=0;state.reveal=false;assert.match(subtitle(),/先听见/);
state.step=2;assert.match(subtitle(),/英文字幕/);
state.track='ls';state.stage=1;assert.match(subtitle(),/仅中文字幕/);assert.doesNotMatch(subtitle(),/Small steps/);
state.stage=2;assert.doesNotMatch(subtitle(),/小小的行动/);
state.stage=4;state.reveal=false;assert.match(subtitle(),/先听见/);
state.sheet='import';assert.match(sheetBody(),/现有普通远端不支持/);
console.log('PASS: actual actions: hard/again requeue, review finish, loop counts, subtitle gates, import warning');
"""
result = subprocess.run(
    ["node", "-"], input=stub + script + tests, text=True, capture_output=True
)
assert result.returncode == 0, result.stderr
print(result.stdout.strip())
print(
    "All focused checks passed. Browser, Swift and server tests intentionally not run."
)
