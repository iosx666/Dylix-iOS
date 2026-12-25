#!/usr/bin/env python3
"""给 iOS 26/27 SDK 包里的 .tbd 补上 arm64 切片。

Xcode 27.x 的 iPhoneOS SDK 把绝大多数 .tbd 的 targets 只声明成
`arm64e-ios, arm64e.x1-ios`，没有 `arm64-ios`。引擎固定用 `-arch arm64`
链接，ld64.lld 找不到匹配切片就直接失败（且错误信息不进构建日志），
表现就是“27.2 / 27.3 SDK 链接失败”。符号表本身是按 target 复用的，
补上 arm64-ios 后即可正常链接 arm64。

用法：python3 scripts/sdk_tbd_arch.py build/sdk-bundle/SDK273.zip [更多 zip]
就地改写 zip 内的 .tbd，其它文件保持不变。
"""
import os
import re
import shutil
import sys
import tempfile
import zipfile
from pathlib import Path

TARGETS = re.compile(r"targets:(\s*)\[([^\]]*)\]")
NEEDED = "arm64-ios"


def normalize(items):
    """去掉 lld 18 不认识的架构（如 arm64e.x1），并在缺少时补 arm64-ios。"""
    kept = [item for item in items if "." not in item.split("-")[0]]
    changed = len(kept) != len(items)
    if any(item.startswith("arm64") for item in kept) and NEEDED not in kept:
        kept.insert(0, NEEDED)
        changed = True
    return kept, changed


def patch_text(text):
    """规范化 targets 列表；其余内容原样保留。"""
    changed = [0]

    def fix(match):
        items = [item.strip() for item in match.group(2).split(",") if item.strip()]
        if not items:
            return match.group(0)
        kept, touched = normalize(items)
        if not touched or not kept:
            return match.group(0)
        changed[0] += 1
        return "targets:" + match.group(1) + "[ " + ", ".join(kept) + " ]"

    return TARGETS.sub(fix, text), changed[0]


def patch_archive(path):
    path = Path(path)
    patched = 0
    handle, temporary = tempfile.mkstemp(prefix=path.stem + ".", suffix=".zip", dir=str(path.parent))
    os.close(handle)
    Path(temporary).unlink()
    with zipfile.ZipFile(path) as source, zipfile.ZipFile(temporary, "w", zipfile.ZIP_DEFLATED) as target:
        for info in source.infolist():
            data = source.read(info.filename)
            if info.filename.endswith(".tbd"):
                text, count = patch_text(data.decode("utf-8", "surrogateescape"))
                if count:
                    patched += 1
                    data = text.encode("utf-8", "surrogateescape")
            target.writestr(info, data)
    if not patched:
        # 没有需要补的 .tbd 时不改写，保持原包字节与哈希不变。
        Path(temporary).unlink()
        return 0
    shutil.move(temporary, path)
    return patched


def main(argv):
    if not argv:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    for name in argv:
        count = patch_archive(name)
        print(f"tbd arm64-ios: {name} 补 {count} 个 .tbd")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
