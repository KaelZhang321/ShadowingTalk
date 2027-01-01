"""Redesign 02: static HTML/JS + actual in-memory action checks, not a browser."""

from html.parser import HTMLParser
from pathlib import Path
import json
import re
import subprocess

ROOT = Path(__file__).parent
HTML = (ROOT / "index.html").read_text()


class CheckHTML(HTMLParser):
    VOID = {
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
    }

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []
        self.ids = set()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            assert attrs["id"] not in self.ids, f"Duplicate id: {attrs['id']}"
            self.ids.add(attrs["id"])
        if tag not in self.VOID:
            self.stack.append(tag)
        for key in ("href", "src"):
            assert not attrs.get(key, "").startswith(("http:", "https:", "//")), (
                "External resource"
            )
        if tag == "button":
            assert "data-action" in attrs, "Button lacks stable action"

    def handle_endtag(self, tag):
        assert self.stack and self.stack.pop() == tag, f"Unbalanced tag {tag}"


def check_markup(text):
    parser = CheckHTML()
    parser.feed(text)
    assert not parser.stack, parser.stack


check_markup(HTML)
script = re.search(r"<script>([\s\S]*?)</script>", HTML).group(1)
syntax = subprocess.run(
    ["node", "--check", "-"], input=script, text=True, capture_output=True
)
assert syntax.returncode == 0, syntax.stderr
assert not re.search(
    r"\b(fetch|XMLHttpRequest|AudioContext|MediaRecorder|getUserMedia|localStorage|sessionStorage)\b",
    script,
)
assert "env(safe-area-inset-bottom)" in HTML
assert "prefers-reduced-motion:reduce" in HTML
assert "min-height:44px" in HTML and "min-height:52px" in HTML
assert 'aria-modal="true"' in script and "setAttribute('inert'" in script
print(
    "PASS: static HTML, inline JS syntax, no external assets/network/media/storage APIs, accessibility hooks"
)

stub = r"""
const assert = require('node:assert/strict');
const fake={innerHTML:'',textContent:'',classList:{toggle(){}},setAttribute(){},removeAttribute(){},focus(){},querySelector(){return {focus(){}}},querySelectorAll(){return []},isConnected:false};
global.document={activeElement:null,getElementById(){return fake},querySelector(){return fake},querySelectorAll(){return []},addEventListener(){}};
global.setTimeout=()=>0;global.clearTimeout=()=>{};
"""
tests = r"""
const snippets=[];
for(const page of ['today','courses','detail','practice','review','profile','complete']){
 S.page=page;
 snippets.push(({today,courses,detail,practice,review,profile,complete})[page]());
}
for(const scenario of ['normal','new','empty','offline','error']){S.scenario=scenario;snippets.push(today(),courses());}
S.scenario='normal';
for(const resource of ['ready','cloud','stale','none','downloading','verifying','failed']){data[0].resource=resource;S.course='small';snippets.push(detail());}
data[0].resource='ready';
for(const track of ['seven','hundred']){S.track=track;for(let i=0;i<names().length;i++){S.step=i;snippets.push(practice(),practiceDock());}}
for(const sheet of Object.keys(sheetTitles)){S.sheet=sheet;snippets.push(sheetBody());}
S.reviewMode='active';for(const card of ['word','phrase','sentence']){S.queue=[card];for(const answer of [false,true]){S.answer=answer;snippets.push(review(),reviewDock());}}
S.reviewMode='done';snippets.push(review(),tabbar());
const renderedActions=[...snippets.join('').matchAll(/data-action="([^"]+)"/g)].map(m=>m[1]);
for(const action of renderedActions)assert.equal(typeof A[action], 'function', 'missing handler '+action);
assert.deepEqual(defaults,[false,false,true,true,false,true,true]);
assert.deepEqual(targets,[1,2,1,0,3,0,0]);
assert.match(tabbar(),/今天/);assert.match(tabbar(),/课程/);assert.match(tabbar(),/复习/);assert.match(tabbar(),/我的/);assert.doesNotMatch(tabbar(),/>下载</);
render=()=>{};renderSheet=()=>{};toast=()=>{};closeSheet=()=>{S.sheet=null};openSheet=id=>{S.sheet=id};
S.page='practice';S.course='small';S.track='seven';S.preview=false;S.step=0;S.laps=0;S.playing=false;
advance();assert.equal(S.step,0);play();assert.equal(S.laps,0);play();assert.equal(S.laps,1);assert.equal(finishPlayback(),false);advance();assert.equal(S.step,1);
play();play();advance();assert.equal(S.step,1);play();play();advance();assert.equal(S.step,2);
S.step=4;S.laps=0;for(let i=0;i<2;i++){play();play();}advance();assert.equal(S.step,4);play();play();advance();assert.equal(S.step,5);
for(let i=0;i<7;i++){S.step=i;S.reveal=false;assert.equal(subtitleMode(),defaults[i]?'both':'hidden');}
S.track='hundred';S.step=0;S.laps=0;S.fullReady=false;S.preview=false;
for(let stage=0;stage<3;stage++){S.step=stage;S.fullReady=false;advance();assert.equal(S.step,stage);play();play();advance();assert.equal(S.step,stage+1);}
S.step=1;S.zhMissing=true;S.early=false;S.playing=false;play();assert.equal(S.playing,false);A.early();play();assert.equal(S.playing,true);stopPlayback();S.zhMissing=false;
S.step=1;assert.equal(subtitleMode(),'zh');S.step=2;assert.equal(subtitleMode(),'en');S.step=4;S.reveal=false;assert.equal(subtitleMode(),'hidden');A.reveal();assert.equal(subtitleMode(),'en');A.jump('4');assert.equal(S.preview,true);assert.equal(S.reveal,false);const oldRounds=S.rounds;advance();assert.equal(S.preview,false);assert.equal(S.rounds,oldRounds);
S.step=3;S.drills=[0,0,0];S.rounds=0;
for(let sentence=0;sentence<3;sentence++){S.sentence=sentence;for(let i=0;i<10;i++){play();play();A.confirmDrill();A.confirmDrill();}assert.equal(S.drills[sentence],10);}
assert.equal(S.rounds,0);advance();assert.equal(S.step,4);
for(let i=0;i<97;i++){play();play();advance();if(i<96){advance();assert.equal(S.rounds,i+1);}}
assert.equal(S.rounds,97);assert.equal(S.page,'complete');
S.page='practice';S.step=0;S.track='seven';data[0].media=false;S.laps=0;S.preview=false;play();advance();assert.equal(S.laps,0);assert.equal(S.step,0);data[0].media=true;data[0].subs=false;play();play();advance();assert.equal(S.step,0);data[0].subs=true;
S.reviewMode='active';S.queue=['word','phrase','sentence'];S.rated=0;S.reinserted=0;S.answer=false;rate('good');assert.equal(S.rated,0);S.answer=true;rate('again');assert.deepEqual(S.queue,['phrase','sentence','word']);S.answer=true;rate('hard');assert.deepEqual(S.queue,['sentence','word','phrase']);assert.equal(S.reinserted,2);
const before=JSON.stringify(S.queue);A.sourcePlay();A.sourceRecord();assert.equal(JSON.stringify(S.queue),before);
for(let i=0;i<3;i++){S.answer=true;rate('good');}assert.equal(S.reviewMode,'done');
S.course='small';S.sentence=0;S.selected=[0];S.phrase=true;A.selectWord('3');assert.deepEqual(S.selected,[0,1,2,3]);
S.scenario='offline';data[0].resource='cloud';A.download();assert.equal(data[0].resource,'cloud');S.scenario='normal';A.download();assert.equal(data[0].resource,'downloading');A.downloadNext();assert.equal(data[0].resource,'verifying');A.downloadNext();assert.equal(data[0].resource,'ready');A.download();A.downloadFail();assert.equal(data[0].resource,'failed');
fake.value='http://public.example';A.connect('ok');assert.match(fake.textContent,/HTTPS/);fake.value='https://learning.example';A.connect('fail');assert.equal(S.connected,false);A.connect('ok');assert.equal(S.connected,true);
A.large();assert.equal(S.large,true);A.motion();assert.equal(S.motion,true);
// Browser-reproduced consistency regressions: inspect actual templates and actions.
S.scenario='normal';S.course='small';S.track='seven';S.step=0;
for(const r of ['cloud','downloading','verifying','failed']){
 data[0].resource=r;assert.doesNotMatch(today(),/>继续学习　↗</);assert.match(today(),/查看并下载本课/);
 A.continue();assert.equal(S.page,'detail');
 const locked=[...detail().matchAll(/<button class="lesson"[^>]*>/g)].map(x=>x[0]);
 assert.equal(locked.length,3);assert.ok(locked.every(x=>x.includes('disabled')));assert.match(detail(),/需先下载并校验媒体/);
}
data[0].resource='ready';A.continue();assert.equal(S.page,'practice');
data[0].resource='stale';assert.match(today(),/离线快照 v1/);A.continue();assert.equal(S.page,'practice');
data[0].media=false;data[0].resource='none';assert.ok([...detail().matchAll(/<button class="lesson"[^>]*>/g)].every(x=>!x[0].includes('disabled')));data[0].media=true;data[0].resource='ready';
for(const scenario of ['new','empty']){S.scenario=scenario;assert.match(today(),/data-action="sheet" data-value="scenarios"/);}
S.scenario='normal';S.sheet='completion';S.step=1;S.laps=1;
assert.match(sheetBody(),/第 1 \/ 2 遍完成，还差 1 遍/);assert.match(sheetBody(),/>再听一遍</);assert.doesNotMatch(sheetBody(),/>确认 \/ 继续下一步</);
S.laps=2;assert.match(sheetBody(),/>确认 \/ 继续下一步</);
S.queue=['phrase','sentence'];S.reviewMode='landing';assert.match(review(),/0 个单词 · 1 个短语 · 1 个句子/);assert.match(today(),/class="count">2</);
A.reviewStart();assert.deepEqual(S.queue,['phrase','sentence']);A.reviewExit();assert.equal(S.queue.length,2);
S.queue=[];assert.match(today(),/class="count">0</);assert.equal(reviewBreakdown(),'0 个单词 · 0 个短语 · 0 个句子');A.reviewReset();assert.equal(S.queue.length,3);
fake.value='https://learning.example';A.connect('fail');assert.match(connection(),/尚未连接 · 本机可用/);assert.doesNotMatch(profile(),/演示已连接/);
S.sheet='connection';assert.match(sheetBody(),/模拟连接失败/);data[0].resource='cloud';A.download();assert.equal(data[0].resource,'cloud');
S.scenario='offline';assert.match(connection(),/离线 · 本机可用/);S.scenario='error';assert.match(connection(),/云库暂不可用/);S.scenario='normal';
A.connect('ok');assert.match(profile(),/演示已连接/);assert.match(connection(),/私人云库 · 演示/);S.sheet='connection';assert.match(sheetBody(),/模拟连接成功/);
S.track='hundred';S.rounds=97;assert.match(complete(),/100LS · 97 遍盲跟完成/);S.track='seven';assert.doesNotMatch(complete(),/97 遍盲跟完成/);
console.log(JSON.stringify({snippets,checks:'PASS: all action handlers; unified navigation; seven loop gates; 100LS complete-unit gates, Chinese hold, 3x10 independent from 97; duplicate credit guards; preview/no-media/no-subtitle; review reveal/reinsert/end; source queue preservation; phrase range; download/error/connection/accessibility toggles'}));
"""
result = subprocess.run(
    ["node", "-"], input=stub + script + tests, text=True, capture_output=True
)
assert result.returncode == 0, result.stderr
payload = json.loads(result.stdout)
for fragment in payload["snippets"]:
    check_markup(fragment)
print(
    f"PASS: {len(payload['snippets'])} generated UI fragments: balanced tags, stable actions, no external resources"
)
print(payload["checks"])
print(
    "SCOPE: no browser, native build/runtime, real playback, network, visual or assistive-technology test executed"
)
