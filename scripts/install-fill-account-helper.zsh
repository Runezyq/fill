#!/bin/zsh
set -euo pipefail
umask 077

app='/Applications/盏 · Fill.app'
worker="$app/Contents/Resources/fill-account-helper.mjs"
label='app.fill.quota.account-helper'
agents="$HOME/Library/LaunchAgents"
plist="$agents/$label.plist"
store=$(/usr/bin/plutil -extract FillExistingStore raw -o - "$app/Contents/Info.plist" 2>/dev/null || print -r -- Fill)
[[ "$store" =~ '^[A-Za-z][A-Za-z0-9]{0,39}$' ]] || exit 1
state_dir="$HOME/Library/Containers/app.fill.quota/Data/Library/Application Support/$store"
domain="gui/$(id -u)"

# Check the installed identity before creating state or registering a launch agent.
if [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist" 2>/dev/null || true)" != 'app.fill.quota' ]]; then
    print -u2 '已停止。请先确认应用版本并完成迁移，现有后台助手和数据未更改。'
    exit 1
fi

node_bin=$(whence -p node || true)
if [[ ! -x "$node_bin" ]]; then
    for binary in /opt/homebrew/bin/node /usr/local/bin/node; do
        if [[ -x "$binary" ]]; then node_bin="$binary"; break; fi
    done
fi
if [[ ! -r "$worker" || ! -x "$node_bin" ]]; then
    print -u2 '需要先安装包含多账号助手脚本的 盏 · Fill 和 Node.js。'
    exit 1
fi

mkdir -p "$agents" "$state_dir"
stage=$(mktemp "$agents/.fill-account-helper.XXXXXX")
trap 'rm -f "$stage"' EXIT
/usr/bin/plutil -create xml1 "$stage"
/usr/bin/plutil -insert Label -string "$label" "$stage"
/usr/bin/plutil -insert ProgramArguments -array "$stage"
/usr/bin/plutil -insert ProgramArguments.0 -string "$node_bin" "$stage"
/usr/bin/plutil -insert ProgramArguments.1 -string "$worker" "$stage"
/usr/bin/plutil -insert ProgramArguments.2 -string "$state_dir" "$stage"
/usr/bin/plutil -insert AssociatedBundleIdentifiers -array "$stage"
/usr/bin/plutil -insert AssociatedBundleIdentifiers.0 -string 'app.fill.quota' "$stage"
/usr/bin/plutil -insert RunAtLoad -bool YES "$stage"
/usr/bin/plutil -insert KeepAlive -bool YES "$stage"
/usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "$stage"
/usr/bin/plutil -insert ProcessType -string Background "$stage"
/usr/bin/plutil -insert StandardOutPath -string /dev/null "$stage"
/usr/bin/plutil -insert StandardErrorPath -string /dev/null "$stage"
/usr/bin/plutil -lint "$stage"
/bin/chmod 600 "$stage"

if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "$domain/$label"
fi
/bin/mv -f "$stage" "$plist"
/bin/launchctl enable "$domain/$label"
/bin/launchctl bootstrap "$domain" "$plist"
print "已安装并启动 Fill 本机账号助手（$label）。"
