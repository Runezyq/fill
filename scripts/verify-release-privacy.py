"""Fail a local Mac package if it would contain paths back to its builder."""
import sys
import unicodedata
from pathlib import Path
from urllib.parse import quote


def path_patterns(roots):
    patterns = set()
    for root in roots:
        for path in (root.absolute(), root.resolve()):
            if path == path.parent:
                raise ValueError("A file system root cannot be used as a build directory")
            raw = str(path)
            variants = {raw}
            if raw.startswith(("/private/tmp/", "/private/var/")):
                variants.add(raw[len("/private"):])
            for name in variants:
                for form in ("NFC", "NFD"):
                    value = unicodedata.normalize(form, name)
                    for text in (value, quote(value)):
                        for encoding in ("utf-8", "utf-16-le", "utf-16-be"):
                            patterns.add(text.encode(encoding))
    return patterns


def verify(volume, roots):
    if not volume.is_dir() or volume.is_symlink():
        raise ValueError("Expected the actual packaging directory")
    patterns = path_patterns(roots)
    checked = 0
    for item in volume.rglob("*"):
        if item.is_symlink():
            if item == volume / "Applications" and item.readlink() == Path("/Applications"):
                continue
            if item.readlink().is_absolute() or volume.resolve() not in item.resolve(strict=True).parents:
                raise ValueError("External link")
        elif item.name in {".git", ".DS_Store", "xcuserdata", ".env", ".build"} or item.suffix == ".dSYM":
            raise ValueError("Development file")
        elif item.is_file():
            payload = item.read_bytes()
            if any(pattern in payload for pattern in patterns):
                raise ValueError("Local path")
            checked += 1
        elif not item.is_dir():
            raise ValueError("Unexpected file")
    if not checked:
        raise ValueError("Empty package")
    return checked


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("用法：verify-release-privacy.py 打包目录 工程目录 编译目录")
    try:
        volume, project, derived = map(Path, sys.argv[1:])
        count = verify(volume, (Path.home(), project, derived, volume))
    except (ValueError, OSError, RuntimeError):
        sys.exit("本地路径检查未通过。请检查构建路径、调试文件与符号链接，已停止打包。")
    print(f"本地路径检查通过，共 {count} 个文件。")
