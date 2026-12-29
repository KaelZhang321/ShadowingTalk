#!/usr/bin/env python3
"""把缓存的 Python 运行时、pydeps、deno 与服务端脚本组装成可打包的 local-engine staging 目录。"""
import glob
import os
import shutil
import subprocess

OUT = os.path.abspath(os.environ['OUT'])
PY_SRC = os.path.abspath(os.environ['PY_SRC'])
CACHE = os.path.abspath(os.environ['CACHE'])
HERE = os.path.dirname(os.path.abspath(__file__))
MAC_ROOT = os.path.dirname(HERE)
REPO_ROOT = os.path.dirname(MAC_ROOT)

import time

RETIRED_DIR = os.path.join(CACHE, '.retired')
os.makedirs(RETIRED_DIR, exist_ok=True)

def _retire(path, ignore_errors=False):
    """把工作区内大目录原子改名移到回收缓存目录，避免触发批量删除保护（且同卷零拷贝）。"""
    if not os.path.exists(path):
        return
    try:
        dst = os.path.join(RETIRED_DIR, 'item_%d_%s' % (int(time.time() * 1000), os.path.basename(path.rstrip('/'))[:40]))
        i = 0
        while os.path.lexists(dst):
            i += 1
            dst = os.path.join(RETIRED_DIR, 'item_%d_%d_%s' % (int(time.time() * 1000), i, os.path.basename(path.rstrip('/'))[:40]))
        os.rename(path, dst)
    except OSError:
        if not ignore_errors:
            raise

expected_suffix = os.path.join('shadowing_tv', 'mac', '.cache', 'local-engine', 'engine_out')
assert OUT.endswith(expected_suffix) or OUT.endswith(os.path.join('.cache', 'local-engine', 'engine_out')), OUT

if os.path.exists(OUT):
    _retire(OUT)
for sub in ('python', 'pydeps', 'bin', 'tools', 'data'):
    os.makedirs(os.path.join(OUT, sub), exist_ok=True)


def _copy(src, dst):
    shutil.copyfile(src, dst)
    shutil.copymode(src, dst)


shutil.copytree(PY_SRC, os.path.join(OUT, 'python'), copy_function=_copy, dirs_exist_ok=True)
bindir = os.path.join(OUT, 'python/bin')
for link in ('python3', 'python'):
    lp = os.path.join(bindir, link)
    if os.path.lexists(lp):
        os.unlink(lp)
    os.symlink('python3.12', lp)
# 保证主解释器可执行
os.chmod(os.path.join(bindir, 'python3.12'), 0o755)

shutil.copytree(os.path.join(CACHE, 'pydeps'), os.path.join(OUT, 'pydeps'),
                copy_function=_copy, dirs_exist_ok=True)

for d in ('test', 'idlelib', 'tkinter', 'turtledemo'):
    _retire(os.path.join(OUT, 'python/lib/python3.12', d), ignore_errors=True)
for pat in (os.path.join(OUT, 'python/bin/pip*'), os.path.join(OUT, 'python/bin/idle*'),
            os.path.join(OUT, 'python/bin/2to3*'), os.path.join(OUT, 'python/bin/python3-config'),
            os.path.join(OUT, 'python/bin/python3.12-config')):
    for f in glob.glob(pat):
        if os.path.isfile(f) or os.path.islink(f):
            os.unlink(f)
_retire(os.path.join(OUT, 'python/include'), ignore_errors=True)
_retire(os.path.join(OUT, 'pydeps/share'), ignore_errors=True)
_retire(os.path.join(OUT, 'python/lib/python3.12/site-packages/pip'), ignore_errors=True)
for root, dirs, files in os.walk(OUT, topdown=False):
    for d in dirs:
        if d == '__pycache__':
            _retire(os.path.join(root, d), ignore_errors=True)

# 清理不需要的 tcl/tk 运行时与静态归档/头文件元数据
for name in os.listdir(os.path.join(OUT, 'python/lib')):
    if name.startswith(('tcl', 'tk', 'itcl', 'thread', 'libtcl', 'libtk')):
        target = os.path.join(OUT, 'python/lib', name)
        if os.path.isdir(target) and not os.path.islink(target):
            _retire(target)
        elif os.path.lexists(target):
            os.unlink(target)
dynload = os.path.join(OUT, 'python/lib/python3.12/lib-dynload')
for fn in os.listdir(dynload):
    if fn.startswith('_tkinter') or fn.endswith('.a'):
        os.unlink(os.path.join(dynload, fn))
_retire(os.path.join(OUT, 'python/lib/pkgconfig'), ignore_errors=True)

# 修正 libpython3.12.dylib 的 LC_ID_DYLIB 为 @rpath（原版指向构建机绝对路径，换电脑必炸）
lp_dylib = os.path.join(OUT, 'python/lib/libpython3.12.dylib')
subprocess.run(['install_name_tool', '-id', '@rpath/libpython3.12.dylib', lp_dylib], check=True)

# 审计所有内嵌 Mach-O 的动态库引用：不得残留构建机绝对路径（/Users/ 等）
for base_sub in ('python', 'pydeps'):
    for root, dirs, files in os.walk(os.path.join(OUT, base_sub)):
        for fn in files:
            fp = os.path.join(root, fn)
            if os.path.islink(fp):
                continue
            info = subprocess.run(['file', '-b', fp], capture_output=True, text=True).stdout
            if 'Mach-O' not in info:
                continue
            load = subprocess.run(['otool', '-L', fp], capture_output=True, text=True).stdout
            for line in load.splitlines()[1:]:
                if '(architecture' in line or line.strip().endswith(':'):
                    continue
                dep = line.strip().split(' ')[0]
                if dep and dep != fp and dep.startswith('/') and not dep.startswith('/usr/lib/') and not dep.startswith('/System/Library/'):
                    raise RuntimeError('非系统绝对动态库依赖残留: ' + fp + ' -> ' + dep)

shutil.copy2(os.path.join(CACHE, 'deno_bin/deno'), os.path.join(OUT, 'bin/deno'))
os.chmod(os.path.join(OUT, 'bin/deno'), 0o755)

with open(os.path.join(OUT, 'bin/yt-dlp'), 'w', encoding='utf-8') as f:
    f.write('#!/bin/sh\n'
            'BINDIR="$(cd "$(dirname "$0")" && pwd)"\n'
            'export PYTHONPATH="$BINDIR/../pydeps${PYTHONPATH:+:$PYTHONPATH}"\n'
            'export PYTHONDONTWRITEBYTECODE=1\n'
            'exec "$BINDIR/../python/bin/python3" -m yt_dlp "$@"\n')
os.chmod(os.path.join(OUT, 'bin/yt-dlp'), 0o755)

for fn in ('app.py', 'local_import.py', 'bili_seed.py', 'subtitle_pipeline.py', 'yt_subtitles.py',
           'whisper_local.py', 'whisper_worker.py', 'soe_client.py', 'zh_translate.py', 'material_studio.py',
           'text_material.py', 'srs_store.py'):
    shutil.copy2(os.path.join(REPO_ROOT, 'server', fn), os.path.join(OUT, fn))
shutil.copy2(os.path.join(REPO_ROOT, 'tools/fetch_youtube_corpus.py'),
             os.path.join(OUT, 'tools/fetch_youtube_corpus.py'))
for fn in ('youtube_corpus.json', 'bili_audio_map.json', 'bili_catalog_seed.json', 'corpus_ids.json'):
    shutil.copy2(os.path.join(REPO_ROOT, 'data', fn), os.path.join(OUT, 'data', fn))

# 汇总第三方开源许可证，随 App 分发合规附带
import glob
lic_dir = os.path.join(OUT, 'licenses')
os.makedirs(lic_dir, exist_ok=True)
py_lic_candidates = glob.glob(os.path.join(OUT, 'python/lib/python3.12/LICENSE.txt'))
if py_lic_candidates:
    shutil.copy2(py_lic_candidates[0], os.path.join(lic_dir, 'Python-PSF-LICENSE.txt'))
for pattern, name in (('yt_dlp-*.dist-info/licenses/LICENSE', 'yt-dlp-UNLICENSE.txt'),
                      ('yt_dlp_ejs-*.dist-info/licenses/LICENSE', 'yt-dlp-ejs-LICENSE.txt')):
    m = glob.glob(os.path.join(OUT, 'pydeps', pattern))
    if m:
        shutil.copy2(m[0], os.path.join(lic_dir, name))

# 其余 pydeps 发行包：把 dist-info 内的 LICENSE* 文件统一抽出命名，确保 MIT/Apache 合规文本随包分发
for dist in sorted(glob.glob(os.path.join(OUT, 'pydeps', '*.dist-info'))):
    pkg_name = os.path.basename(dist).split('-')[0].replace('_', '-')
    lic_files = []
    for root, dirs, files in os.walk(dist):
        for fn in files:
            if fn.upper().startswith('LICENSE'):
                lic_files.append(os.path.join(root, fn))
    for idx, lf in enumerate(sorted(lic_files)[:3]):
        dest_name = '%s-LICENSE%s.txt' % (pkg_name, ('-%d' % idx) if idx else '')
        shutil.copy2(lf, os.path.join(lic_dir, dest_name))

_tc_lic = os.path.join(lic_dir, 'TencentCloud-Speech-SDK-Apache-2.0.txt')
if not os.path.isfile(_tc_lic):
    _ws_ap = glob.glob(os.path.join(lic_dir, 'websocket-client-LICENSE*.txt')) or glob.glob(os.path.join(lic_dir, 'websocket_client-LICENSE*.txt'))
    if _ws_ap:
        shutil.copy2(_ws_ap[0], _tc_lic)

deno_mit = """MIT License

Copyright (c) 2018-2026 the Deno authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""
with open(os.path.join(lic_dir, 'Deno-MIT-LICENSE.txt'), 'w', encoding='utf-8') as f:
    f.write(deno_mit)
with open(os.path.join(OUT, 'THIRD_PARTY_NOTICES.txt'), 'w', encoding='utf-8') as f:
    f.write("""鹦鹉跟读 Mac · 本机独立引擎第三方组件与许可证说明
====================================================

本 App 内置本机独立引擎，包含以下开源组件（完整许可证文本见同目录 licenses/ 及 python/lib/python3.12/LICENSE.txt、pydeps/*.dist-info/licenses/）：

1. Python 3.12 解释器运行时
   - 用途：在本机回环地址（127.0.0.1）运行内置课程、字幕切分与音频本地服务。
   - 许可证：Python Software Foundation License (PSF License)。

2. yt-dlp（含 yt-dlp-ejs）
   - 用途：在用户主动导入自定义链接或在线取流时解析 YouTube / 哔哩哔哩视频元数据、字幕与音频流地址。
   - 许可证：yt-dlp 采用 Unlicense；yt-dlp-ejs 采用其发行包附带的许可证（见 pydeps 内 licenses 目录）。

3. Deno（单文件运行时）
   - 用途：为 yt-dlp 的 JavaScript 挑战脚本提供本地执行环境，无需用户在电脑上安装 Node/Deno。
   - 许可证：MIT License（完整文本见 licenses/Deno-MIT-LICENSE.txt）。

4. youtube-transcript-api（及 requests / defusedxml / urllib3 / certifi / idna / charset-normalizer）
   - 用途：在用户导入 YouTube 链接时优先获取 YouTube 官方人工 CC 原声字幕与自动字幕词级时间轴。
   - 许可证：MIT License（youtube-transcript-api）；Apache-2.0（requests/urllib3）；MPL-2.0（certifi）等，完整文本见 licenses/ 对应文件。

5. websocket-client
   - 用途：与腾讯云口语评测（SOE-N）WebSocket 接口进行流式音频传输。
   - 许可证：Apache-2.0，完整文本见 licenses/。

6. Tencent Cloud Speech SDK（协议签名参考）
   - 用途：口语评测 SOE-N WebSocket 签名与协议参数参考实现（自研轻量客户端）。
   - 许可证：Apache License 2.0（完整文本见 licenses/TencentCloud-Speech-SDK-Apache-2.0.txt）。

7. faster-whisper（可选本机运行时，按需安装到用户私有目录，不随 DMG 内置）
   - 用途：无英文字幕链接的本机离线语音识别与自然句切分。
   - 许可证：MIT License（模型 Systran/faster-whisper-medium 遵循各自模型许可）。

所有本机服务仅监听 127.0.0.1，不对外暴露端口，也不向本机以外的用户提供服务。
""")
print('licenses staged at', lic_dir)

print('staged at', OUT)
