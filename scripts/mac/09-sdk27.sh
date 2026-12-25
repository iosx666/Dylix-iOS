#!/bin/bash
# 生成物 9：可选 iOS 27.2 SDK 归档 -> build/embedded-SDK27.zip
#   ./scripts/mac/09-sdk27.sh /Applications/Xcode_27.2.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS27.2.sdk
# 产出：build/embedded-SDK27.zip（供打包引用）、build/sdk-bundle/SDK27Resource.plist（随 App 内嵌）、
#       build/sdk27-<sha16>.zip（上传 dylib.cn 用），并把 sdk27 行登记到 DylixResources/DownloadResources.json。
# 该步依赖 Xcode 自带 iPhoneOS 27.2 SDK；未传路径时回退到 xcrun 当前选中的 SDK。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

python3 - "$@" <<'PY'
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

VERSION = os.environ.get("SDK_VERSION", "27.2")
IDENTIFIER = os.environ.get("SDK_ID", "sdk27")
STEM = os.environ.get("SDK_STEM", "SDK27")
root = Path.cwd()


def fail(message):
    raise SystemExit(f"ERROR: {message}")


argument = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("DYLIX_SDK_27", "")
if argument:
    sdk = Path(argument)
else:
    try:
        current = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
    except Exception:
        fail("未提供 SDK 路径且 xcrun 不可用；请传入 iPhoneOS27.2.sdk 路径")
    sdk = Path(current)

settings = sdk / "SDKSettings.plist"
if not settings.is_file():
    fail(f"缺少 {settings}")
version = plistlib.loads(settings.read_bytes()).get("Version")
if str(version) != VERSION:
    fail(f"SDKSettings.plist Version 应为 {VERSION}，实际 {version!r}（请换 Xcode 27.2 自带的 SDK）")
if not (sdk / "usr/include/stdio.h").is_file():
    fail(f"SDK 不完整：{sdk}")

build = root / "build"
build.mkdir(exist_ok=True)
archive_path = build / f"embedded-{STEM}.zip"
handle, temporary_name = tempfile.mkstemp(prefix=f"embedded-{STEM}.", suffix=".zip", dir=build)
os.close(handle)
temporary = Path(temporary_name)
try:
    with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(p for p in sdk.rglob("*") if p.is_file()):
            relative = path.relative_to(sdk)
            if any(part in ("__MACOSX", ".DS_Store") or part.startswith(".") for part in relative.parts):
                continue
            archive.write(path, relative.as_posix())
    with zipfile.ZipFile(temporary) as archive:
        names = set(archive.namelist())
    for required in ("SDKSettings.plist", "usr/include/stdio.h"):
        if required not in names:
            fail(f"生成的归档缺少 {required}")
    # Xcode 27.x 的 .tbd 只声明 arm64e，补上 arm64-ios 才能用 -arch arm64 链接
    subprocess.run([sys.executable, str(root / "scripts" / "sdk_tbd_arch.py"), str(temporary)], check=True)
    os.replace(temporary, archive_path)
finally:
    if temporary.exists():
        temporary.unlink()

digest = hashlib.sha256(archive_path.read_bytes()).hexdigest()
staged = build / f"{IDENTIFIER}-{digest[:16]}.zip"
shutil.copy2(archive_path, staged)

plist_dir = build / "sdk-bundle"
plist_dir.mkdir(exist_ok=True)
with (plist_dir / f"{STEM}Resource.plist").open("wb") as stream:
    plistlib.dump({"version": VERSION, "sha256": digest}, stream, fmt=plistlib.FMT_XML, sort_keys=True)

manifest_path = root / "DylixResources/DownloadResources.json"
rows = json.loads(manifest_path.read_text(encoding="utf-8"))
row = {
    "id": IDENTIFIER,
    "title": f"iOS {VERSION} SDK",
    "file": staged.name,
    "bytes": staged.stat().st_size,
    "sha256": digest,
    "url": f"https://dylib.cn/downloads/dylix/v1/{staged.name}",
}
rows = [item for item in rows if item.get("id") != IDENTIFIER] + [row]
manifest_path.write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

print(f"OK   {archive_path} ({archive_path.stat().st_size} bytes)")
print(f"OK   {plist_dir}/{STEM}Resource.plist sha256={digest}")
print(f"OK   上传用 {staged.name} ({row['bytes']} bytes)")
print(f"OK   已登记 {manifest_path} 的 {IDENTIFIER} 行")
PY
