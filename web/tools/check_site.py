#!/usr/bin/env python3
"""Offline static checks and explicit release blocker; not legal approval."""
import argparse
from datetime import date
from html.parser import HTMLParser
import json
from pathlib import Path
import re
from urllib.parse import urlsplit, unquote

ROOT = Path(__file__).resolve().parents[1]


class Page(HTMLParser):
    def __init__(self, content):
        super().__init__(convert_charrefs=True)
        self.tags, self.ids, self.links = [], [], []
        self.feed(content)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.tags.append((tag, attrs))
        if 'id' in attrs:
            self.ids.append(attrs['id'])
        for key in ('href', 'src'):
            if key in attrs:
                self.links.append((tag, key, attrs[key]))


def inspect(root=ROOT, *, public=False):
    errors, pages = [], {}
    config = json.loads((root/'config.json').read_text())
    for path in sorted(root.glob('*.html')):
        content = path.read_text()
        page = pages[path.name] = Page(content)
        required = ('html', 'head', 'title', 'main', 'nav', 'footer')
        for tag in required:
            if not any(t == tag for t, _ in page.tags):
                errors.append(f'{path.name}: missing {tag}')
        if not any(urlsplit(link).path == 'cookies.html' for _, _, link in page.links):
            errors.append(f'{path.name}: cookie preview route is missing from navigation')
        if len(page.ids) != len(set(page.ids)):
            errors.append(f'{path.name}: duplicate IDs')
        if not any(t == 'html' and a.get('lang') == 'en' for t, a in page.tags):
            errors.append(f'{path.name}: missing language')
        if not any(t == 'meta' and a.get('name') == 'viewport' for t, a in page.tags):
            errors.append(f'{path.name}: missing responsive viewport')
        if any(t == 'form' for t, _ in page.tags):
            errors.append(f'{path.name}: report transmission is not configured; form forbidden')
        if not public and 'data-private-preview' not in content:
            errors.append(f'{path.name}: missing private-preview marker')
        if public and 'data-private-preview' in content:
            errors.append(f'{path.name}: still marked private preview; replace with reviewed release content')
        for tag, key, link in page.links:
            url = urlsplit(link)
            if url.scheme or url.netloc:
                if tag in ('script', 'link', 'img', 'iframe'):
                    errors.append(f'{path.name}: external resource forbidden: {link}')
                continue
            target = (path.parent/unquote(url.path)).resolve() if url.path else path
            if not target.is_relative_to(root.resolve()) or not target.is_file():
                errors.append(f'{path.name}: broken/outside local link: {link}')
            elif url.fragment:
                target_page = Page(target.read_text())
                if unquote(url.fragment) not in target_page.ids:
                    errors.append(f'{path.name}: missing anchor: {link}')
    for required in ('index.html', 'privacy.html', 'terms.html', 'cookies.html'):
        if required not in pages:
            errors.append(f'Missing route: {required}')
    if public:
        if config.get('mode') != 'public': errors.append('Configuration is not approved for public mode')
        if not config.get('operator_name'): errors.append('Real operator identity is missing')
        if config.get('support_contact_verified') is not True: errors.append('Operator has not verified support contact')
        email = config.get('support_email') or ''
        if not re.fullmatch(r'[^\s@]+@[^\s@]+\.[^\s@]+', email) or email.rsplit('@', 1)[-1] in ('example.com', 'example.org', 'example.net'):
            errors.append('Verified support contact is missing')
        origin = urlsplit(config.get('public_origin') or '')
        if origin.scheme != 'https' or not origin.hostname or origin.hostname in ('localhost', '127.0.0.1', 'example.com') or origin.username or origin.password or origin.query or origin.fragment:
            errors.append('Real public HTTPS origin is missing or invalid')
        commit = config.get('release_commit') or ''
        if not re.fullmatch(r'[0-9a-f]{7,40}', commit): errors.append('Reviewed release commit is missing')
        if config.get('hosting_data_review_complete') is not True: errors.append('Hosting/log/provider data review is incomplete')
        if config.get('cookie_inventory_review_complete') is not True: errors.append('Website cookie/storage inventory review is incomplete')
        if config.get('cookie_inventory_reviewed_commit') != commit or not commit: errors.append('Website cookie/storage inventory is not bound to the release commit')
        for name in ('privacy', 'terms', 'cookies'):
            record = config.get(name, {})
            if record.get('path') != f'{name}.html': errors.append(f'{name}: configured route does not match checked document')
            if record.get('approved') is not True or record.get('reviewed_commit') != commit:
                errors.append(f'{name}: approval is missing or does not match release commit')
            try: date.fromisoformat(record.get('effective_date') or '')
            except ValueError: errors.append(f'{name}: effective date is missing')
            path = root/f'{name}.html'
            if path.is_file() and 'data-policy-approved' not in path.read_text():
                errors.append(f'{name}: approved full document has not replaced preview')
    return errors


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--public', action='store_true', help='Fail unless publication prerequisites are completed')
    options = parser.parse_args()
    problems = inspect(public=options.public)
    for problem in problems: print(f'BLOCKED: {problem}')
    print('PASS: offline preview structure and local links' if not problems else f'FAILED: {len(problems)} blocker(s)')
    raise SystemExit(bool(problems))
