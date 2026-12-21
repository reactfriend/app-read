"""给 FileReaderUI 每个文件加 `#if !os(macOS)` 模块级守卫。

原因：这一层视图直接引用 iOS-only 组件（UIKit、PDFKit 视图、QuickLook、PKCanvasView），
macOS 上整包 `swift test` 会在编译 UI 时失败，连带 CoreTests 跑不起来。
用 `!os(macOS)` 而不是 `os(iOS)`：Windows 上守卫为真，本地 `swiftc -parse` 仍能覆盖语法。
"""

import pathlib
import sys

ROOT = pathlib.Path('Sources/FileReaderUI')
GUARD = '#if !os(macOS)\n'


def balance(text: str) -> int:
    open_count = sum(1 for line in text.splitlines() if line.strip().startswith('#if'))
    end_count = sum(1 for line in text.splitlines() if line.strip() == '#endif')
    return open_count - end_count


def transform(path: pathlib.Path) -> str:
    # newline='' 关闭通用换行转换：仓库统一用 LF，Windows 上写回不能变成 CRLF
    with path.open(encoding='utf-8', newline='') as handle:
        text = handle.read()
    lines = text.splitlines(keepends=True)
    index = next(i for i, line in enumerate(lines) if line.strip())
    first = lines[index].strip()

    if first in ('#if os(iOS)', '#if os(iOS) || os(macOS)'):
        lines[index] = GUARD
        action = '改写已有守卫'
    elif first.startswith('#if'):
        lines.insert(index, GUARD)
        action = '外层再包一层'
    else:
        lines.insert(index, GUARD)
        action = '新增守卫'

    if action != '改写已有守卫':
        if not lines[-1].endswith('\n'):
            lines[-1] += '\n'
        lines.append('#endif\n')

    new_text = ''.join(lines)
    if balance(new_text) != 0:
        raise SystemExit(f'{path} 的 #if / #endif 不配对（差值 {balance(new_text)}）')
    with path.open('w', encoding='utf-8', newline='') as handle:
        handle.write(new_text)
    return action


def main() -> int:
    files = sorted(ROOT.rglob('*.swift'))
    for path in files:
        if '#if !os(macOS)' in path.read_text(encoding='utf-8').splitlines()[0]:
            print(f'{"已守卫，跳过":<10} {path.as_posix()}')
            continue
        print(f'{transform(path):<10} {path.as_posix()}')
    print(f'共 {len(files)} 个文件')

    for path in files:
        text = path.read_text(encoding='utf-8')
        if balance(text) != 0:
            print(f'!! {path} 守卫不配对')
            return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
