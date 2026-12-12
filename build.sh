#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
configuration="${1:-release}"
if [[ "$configuration" != release && "$configuration" != debug ]]; then
    printf '%s\n' 'Uso: ./build.sh [release|debug]' >&2
    exit 64
fi

swift build -c "$configuration"
bin="$(swift build -c "$configuration" --show-bin-path)"
app="$PWD/build/Markdown Review.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/MarkdownReview" "$app/Contents/MacOS/MarkdownReview"
install -m 755 "$bin/markdown-review" "$PWD/build/markdown-review"
install -m 755 "$bin/markdown-review" "$app/Contents/MacOS/markdown-review"
install -m 644 Packaging/Info.plist "$app/Contents/Info.plist"
install -m 644 Packaging/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
for resource in Sources/MarkdownReview/Resources/*; do
    install -m 644 "$resource" "$app/Contents/Resources/"
done
codesign --force --sign - "$app"
printf '\nApp: %s\nCLI: %s\n' "$app" "$PWD/build/markdown-review"
