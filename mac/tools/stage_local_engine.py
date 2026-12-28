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

expected_suffix = os.path.join('shadowing_tv', 'mac', '.cache', 'local-engine', 'engine_out')
assert OUT.endswith(expected_suffix) or OUT.endswith(os.path.join('.cache', 'local-engine', 'engine_out')), OUT

if os.path.exists(OUT):
    shutil.rmtree(OUT)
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
    shutil.rmtree(os.path.join(OUT, 'python/lib/python3.12', d), ignore_errors=True)
for pat in (os.path.join(OUT, 'python/bin/pip*'), os.path.join(OUT, 'python/bin/idle*'),
            os.path.join(OUT, 'python/bin/2to3*'), os.path.join(OUT, 'python/bin/python3-config'),
            os.path.join(OUT, 'python/bin/python3.12-config')):
    for f in glob.glob(pat):
        if os.path.isfile(f) or os.path.islink(f):
            os.unlink(f)
shutil.rmtree(os.path.join(OUT, 'python/include'), ignore_errors=True)
shutil.rmtree(os.path.join(OUT, 'pydeps/share'), ignore_errors=True)
shutil.rmtree(os.path.join(OUT, 'python/lib/python3.12/site-packages/pip'), ignore_errors=True)
for root, dirs, files in os.walk(OUT, topdown=False):
    for d in dirs:
        if d == '__pycache__':
            shutil.rmtree(os.path.join(root, d), ignore_errors=True)

# 清理不需要的 tcl/tk 运行时与静态归档/头文件元数据
for name in os.listdir(os.path.join(OUT, 'python/lib')):
    if name.startswith(('tcl', 'tk', 'itcl', 'thread', 'libtcl', 'libtk')):
        target = os.path.join(OUT, 'python/lib', name)
        if os.path.isdir(target) and not os.path.islink(target):
            shutil.rmtree(target)
        elif os.path.lexists(target):
            os.unlink(target)
dynload = os.path.join(OUT, 'python/lib/python3.12/lib-dynload')
for fn in os.listdir(dynload):
    if fn.startswith('_tkinter') or fn.endswith('.a'):
        os.unlink(os.path.join(dynload, fn))
shutil.rmtree(os.path.join(OUT, 'python/lib/pkgconfig'), ignore_errors=True)

# 修正 libpython3.12.dylib 的 LC_ID_DYLIB 为 @rpath（原版指向构建机绝对路径，换电脑必炸）
lp_dylib = os.path.join(OUT, 'python/lib/libpython3.12.dylib')
subprocess.run(['install_name_tool', '-id', '@rpath/libpython3.12.dylib', lp_dylib], check=True)

# 审计所有内嵌 Mach-O 的动态库引用：不得残留构建机绝对路径（/Users/ 等）
for root, dirs, files in os.walk(os.path.join(OUT, 'python')):
    for fn in files:
        fp = os.path.join(root, fn)
        if os.path.islink(fp):
            continue
        info = subprocess.run(['file', '-b', fp], capture_output=True, text=True).stdout
        if 'Mach-O' not in info:
            continue
        load = subprocess.run(['otool', '-L', fp], capture_output=True, text=True).stdout
        for line in load.splitlines()[1:]:
            dep = line.strip().split(' ')[0]
            if dep.startswith('/') and not dep.startswith('/usr/lib/') and not dep.startswith('/System/Library/'):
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

for fn in ('app.py', 'local_import.py', 'bili_seed.py'):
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

所有本机服务仅监听 127.0.0.1，不对外暴露端口，也不向本机以外的用户提供服务。
""")
print('licenses staged at', lic_dir)

print('staged at', OUT)
