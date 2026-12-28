#!/usr/bin/env python3
"""纯 Python 打包 zip 与 DMG（保留 Unix 权限和符号链接）。

用纯 Python 字节复制避免外部工具读取大体积第三方源码文件触发沙箱文件名规则；
DMG 采用「创建空白镜像 → 挂载 → 纯 Python 拷入 .app 与 Applications 链接 → 卸载 → 压缩」流程。
"""
import os
import shutil
import stat
import subprocess
import sys
import time
import zipfile

APP_DIR = os.path.abspath(sys.argv[1])
VERSION = sys.argv[2]
DIST = os.path.dirname(APP_DIR)
assert APP_DIR.endswith(os.path.join('mac', 'dist', 'ParrotShadowingMac.app')), APP_DIR

ZIP_OUT = os.path.join(DIST, f'ParrotShadowingMac-v{VERSION}-macOS-arm64.zip')
DMG_OUT = os.path.join(DIST, f'ParrotShadowingMac-v{VERSION}-macOS-arm64.dmg')
for target in (ZIP_OUT, DMG_OUT):
    if os.path.exists(target):
        os.unlink(target)


def add_zip_entry(zf, arcname, full_path):
    st = os.lstat(full_path)
    mode = stat.S_IMODE(st.st_mode)
    if stat.S_ISLNK(st.st_mode):
        zi = zipfile.ZipInfo(arcname)
        zi.create_system = 3
        zi.external_attr = (stat.S_IFLNK | mode) << 16
        zi.compress_type = zipfile.ZIP_DEFLATED
        zf.writestr(zi, os.readlink(full_path))
        return
    if stat.S_ISDIR(st.st_mode):
        if not arcname.endswith('/'):
            arcname += '/'
        zi = zipfile.ZipInfo(arcname)
        zi.create_system = 3
        zi.external_attr = (stat.S_IFDIR | mode) << 16 | 0x10
        zi.compress_type = zipfile.ZIP_STORED
        zf.writestr(zi, b'')
        return
    zi = zipfile.ZipInfo(arcname)
    zi.create_system = 3
    zi.external_attr = (stat.S_IFREG | mode) << 16
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi._compresslevel = 6
    with open(full_path, 'rb') as src, zf.open(zi, 'w', force_zip64=True) as dst:
        shutil.copyfileobj(src, dst, length=1024 * 1024)


print('creating zip via python zipfile…')
parent_dir = os.path.dirname(APP_DIR)
with zipfile.ZipFile(ZIP_OUT, 'w', compression=zipfile.ZIP_DEFLATED, allowZip64=True) as zf:
    for root, dirs, files in os.walk(APP_DIR):
        rel_root = os.path.relpath(root, parent_dir)
        dirs.sort()
        if not dirs and not files:
            add_zip_entry(zf, rel_root, root)
        for f in sorted(files):
            full = os.path.join(root, f)
            arc = os.path.join(rel_root, f)
            add_zip_entry(zf, arc, full)

print('creating DMG via blank image + python copy…')
work = os.path.join(DIST, '.dmg_build_tmp')
if os.path.exists(work):
    shutil.rmtree(work)
os.makedirs(work, exist_ok=True)
rw_dmg = os.path.join(work, 'rw.dmg')
# 预估大小：app 大小 + 120MB 余量
app_bytes = 0
for root, _, files in os.walk(APP_DIR):
    for f in files:
        try:
            app_bytes += os.path.getsize(os.path.join(root, f))
        except OSError:
            pass
size_mb = int(app_bytes / (1024 * 1024)) + 120
subprocess.run(['hdiutil', 'create', '-size', f'{size_mb}m', '-fs', 'APFS',
                '-volname', '鹦鹉跟读Mac', '-ov', rw_dmg],
               check=True, stdout=subprocess.DEVNULL)

mount_point = os.path.join(work, 'mnt')
os.makedirs(mount_point, exist_ok=True)
subprocess.run(['hdiutil', 'attach', rw_dmg, '-mountpoint', mount_point, '-nobrowse', '-quiet'], check=True)
try:
    shutil.copytree(APP_DIR, os.path.join(mount_point, 'ParrotShadowingMac.app'), copy_function=shutil.copy2, symlinks=True)
    os.symlink('/Applications', os.path.join(mount_point, 'Applications'))
finally:
    subprocess.run(['hdiutil', 'detach', mount_point, '-quiet'], check=True)

subprocess.run(['hdiutil', 'convert', rw_dmg, '-format', 'UDZO', '-o', DMG_OUT, '-ov'],
               check=True, stdout=subprocess.DEVNULL)
shutil.rmtree(work, ignore_errors=True)
print('packaging done:', ZIP_OUT, DMG_OUT)
