"""بيتأكد إن site/texts.json (نصوص بتتغيّر من السيرفر) سليم قبل ما يترفع:
كل مفتاح موجود في التطبيق، من النوع اللي ينفع يتغيّر، ومتغيراته {كده} هي نفسها بتاعة الأصل.
  python3 tools/check_texts.py   (بيتشغّل في الـ CI)"""
import json, re, sys

EN = json.load(open('lib/l10n/app_en.arb'))
AR = json.load(open('lib/l10n/app_ar.arb'))
T = json.load(open('site/texts.json'))
errors = []
if not isinstance(T, dict) or set(T) - {'ar', 'en'}:
    errors.append('top level must be {"ar": {...}, "en": {...}}')
for lang in ('ar', 'en'):
    for key, val in (T.get(lang) or {}).items():
        where = f'{lang}.{key}'
        if key.startswith('@') or key not in EN:
            errors.append(f'{where}: no such text in the app'); continue
        ph = (EN.get('@' + key) or {}).get('placeholders', {})
        if any('format' in (m or {}) for m in ph.values()) or any(', plural,' in v or ', select,' in v for v in (EN[key], AR.get(key, ''))):
            errors.append(f'{where}: plural/formatted text cannot be changed from the server (needs a build)'); continue
        if not isinstance(val, str) or not val.strip():
            errors.append(f'{where}: empty'); continue
        if len(val) > 400:
            errors.append(f'{where}: longer than 400 characters')
        used = set(re.findall(r'\{(\w+)\}', val))
        if used != set(ph):
            errors.append(f'{where}: placeholders {sorted(used)} must be exactly {sorted(ph)}')
        if '{' in re.sub(r'\{\w+\}', '', val) or '}' in re.sub(r'\{\w+\}', '', val):
            errors.append(f'{where}: stray brace')
if errors:
    sys.exit('site/texts.json:\n  ' + '\n  '.join(errors))
print('texts.json ok:', sum(len(T.get(l) or {}) for l in ('ar', 'en')), 'overrides')
