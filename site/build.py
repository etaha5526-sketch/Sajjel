#!/usr/bin/env python3
"""Builds the public pages both stores ask for: privacy, terms, account deletion.

The texts are the ones inside the app, so the two can never differ.
Usage: site/build.py <output folder> <contact address or phone> [--draft]
"""
import html
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BRANDING = (ROOT / 'app/lib/core/config/app_branding.dart').read_text(encoding='utf-8')
APP = re.search(r"nameAr = '([^']+)'", BRANDING).group(1)
APP_EN = re.search(r"nameEn = '([^']+)'", BRANDING).group(1)

STYLE = """
:root{color-scheme:light}
body{margin:0;background:#F3F6F3;color:#10201C;font:17px/1.8 "IBM Plex Sans Arabic",Tahoma,sans-serif}
header{background:#0B3D33;color:#fff}
header div,main,footer{max-width:42rem;margin:auto;padding:1rem 1.25rem}
header a{color:#fff;font-weight:700;font-size:1.35rem;text-decoration:none}
nav{display:flex;flex-wrap:wrap;gap:.25rem 1.25rem}
nav a{font-weight:400;font-size:1rem;padding:.6rem 0;text-decoration:underline}
h1{font-size:1.6rem;line-height:1.4}h2{font-size:1.2rem;margin-top:2rem}
main a{color:#12594A}li{margin:.35rem 0}
.draft{background:#8A5200;color:#fff;padding:.75rem 1.25rem;text-align:center}
"""

DELETE = """طلب حذف الحساب في {app} ({app_en}).

# من التطبيق
- افتح قائمة الحساب.
- اختار "حذف الحساب".
- دوس على "اطلب حذف الحساب".

# من غير التطبيق
ابعت لنا على {contact} واكتب نوع الحساب واسم المستخدم. لو إنت طالب اكتب كود السنتر ورقمك فيه. متبعتش كلمة السر لأي حد. هنتأكد إن الحساب بتاعك قبل ما ننفّذ.

# بيتمسح إيه
الدخول وكلمة السر ورقم التليفون والتنبيهات، خلال 30 يوم من الطلب. تقدر ترجع في الطلب قبل التنفيذ.

# بيفضل إيه
الاسم والإيصالات والحضور والدرجات بتفضل عند السنتر كسجلات ليه. ممكن تطلب من السنتر يصححها أو يمسحها. سجلات الفلوس ممكن تفضل للمدة اللي القانون بيطلبها.
"""


def body(text, contact):
    """The small format of app/assets/legal: '# ' heading, '- ' list, else paragraph."""
    out, in_list = [], False
    text = text.replace('{app_en}', APP_EN).replace('{app}', APP).replace('{contact}', contact)
    for line in filter(None, map(str.strip, text.splitlines())):
        if line.startswith('- ') != in_list:
            in_list = not in_list
            out.append('<ul>' if in_list else '</ul>')
        safe = html.escape(line.removeprefix('- ').removeprefix('# '))
        tag = 'li' if in_list else 'h2' if line.startswith('# ') else 'p'
        out.append(f'<{tag}>{safe}</{tag}>')
    return '\n'.join(out + (['</ul>'] if in_list else []))


def main():
    args = [a for a in sys.argv[1:] if a != '--draft']
    if len(args) != 2 or not args[1].strip():
        sys.exit(__doc__)
    target, contact = pathlib.Path(args[0]), args[1].strip()
    legal = ROOT / 'app/assets/legal'
    pages = {
        'privacy': ('سياسة الخصوصية', (legal / 'privacy.txt').read_text(encoding='utf-8')),
        'terms': ('شروط الاستخدام', (legal / 'terms.txt').read_text(encoding='utf-8')),
        'delete-account': ('حذف الحساب', DELETE),
    }
    links = ''.join(f'<a href="{name}.html">{title}</a>' for name, (title, _) in pages.items())
    draft = '<p class="draft">مسودة لم تُراجع قانونيًا بعد</p>' if '--draft' in sys.argv else ''
    target.mkdir(parents=True, exist_ok=True)

    def page(title, content):
        return f"""<!DOCTYPE html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
<meta name="referrer" content="no-referrer">
<title>{title} - {APP}</title><style>{STYLE}</style></head><body>
{draft}<header><div><a href="index.html">{APP}</a><nav>{links}</nav></div></header>
<main><h1>{title}</h1>
{content}</main>
<footer><p>للتواصل: {html.escape(contact)}</p></footer>
</body></html>
"""

    tagline = re.search(r"taglineAr = '([^']+)'", BRANDING).group(1)
    (target / 'index.html').write_text(page(tagline, f'<p>{APP} تطبيق لإدارة السناتر التعليمية.</p>'), encoding='utf-8')
    for name, (title, text) in pages.items():
        (target / f'{name}.html').write_text(page(title, body(text, contact)), encoding='utf-8')
    print(f'{len(pages) + 1} pages in {target}')


main()
