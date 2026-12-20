#!/usr/bin/env python3
"""Regenerate the signed module pack with the Python standard library."""
from pathlib import Path
from io import BytesIO
import hashlib, json, zipfile

root = Path(__file__).resolve().parent.parent
resources = root / 'native-ios/Packages/TokenfieldCore/Sources/TokenfieldCore/Resources'
modules = [
    ('activity', '实时活动', '显示 Agent 正在做什么、等待确认的步骤和菜单栏进度。', 'waveform.path.ecg',
     ['tasks', 'menu.activity', 'alerts.task']),
    ('spending', '花费与额度', '按 API 统计花费，管理每日金额和共享周额度提醒。', 'chart.line.uptrend.xyaxis',
     ['usage.meter', 'usage.thresholds']),
    ('ledger', '订阅账本', '管理订阅、价格比较、账单和续费提醒。', 'wallet.pass',
     ['ledger', 'ledger.reminders', 'ledger.exchange']),
    ('accounts', '多账号', '管理个人订阅与 API，在有授权的账号之间切换。', 'person.2',
     ['accounts', 'handoff']),
    ('calendar', '算力日历', '在活动中查看各工具的额度和重置时间。', 'calendar',
     ['calendar']),
    ('sharing', '分享卡片', '生成用量卡片，管理本机导出和 GitHub 发布。', 'square.and.arrow.up',
     ['cards', 'cards.schedule']),
    ('cache', '缓存管理', '按需查看 Agent 的渲染缓存，确认后移至废纸篓。', 'externaldrive',
     ['cache.preview', 'cache.trash'])
]

def data(obj):
    return (json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(',', ':')) + '\n').encode()

archive = BytesIO()
index = []
with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED) as z:
    for ident, title, detail, symbol, features in modules:
        name = ident + '.json'
        entry = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0))
        entry.compress_type = zipfile.ZIP_DEFLATED
        entry.create_system = 3
        entry.external_attr = 0o100644 << 16
        body = data(dict(version=1, id=ident, features=features))
        z.writestr(entry, body)
        index.append(dict(id=ident, title=title, detail=detail, symbol=symbol,
            offset=entry.header_offset + 30 + len(name), size=len(body),
            length=entry.compress_size, checksum=hashlib.sha256(body).hexdigest()))
(resources / 'Features.zip').write_bytes(archive.getvalue())
(resources / 'FeatureIndex.json').write_bytes(data(index))
print('Modules:', len(index), 'Packed:', len(archive.getvalue()))
