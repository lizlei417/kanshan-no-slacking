"""Stage runtime resources in an app bundle without writing to the art directory.

Asset resolution order:
1. KANSHAN_ASSETS_DIR environment variable (HD source pack + Pillow).
2. Adjacent ../kanshan_pet_assets_v1.0 (HD source pack + Pillow, when present).
3. KANSHAN_RUNTIME_RESOURCES or ./RuntimeResources (pre-staged resources, Python stdlib only).
"""
import base64, binascii, json, os, shutil, sys, plistlib
from pathlib import Path
from urllib.parse import urlsplit

dest = Path(sys.argv[1])
here = Path(__file__).resolve().parent
env_src = os.environ.get('KANSHAN_ASSETS_DIR')
hd_src = Path(env_src).expanduser() if env_src else (here.parent / 'kanshan_pet_assets_v1.0')
runtime_src = Path(os.environ.get('KANSHAN_RUNTIME_RESOURCES', here / 'RuntimeResources')).expanduser()
dest.mkdir(parents=True, exist_ok=True)


def pack_from_hd(src: Path):
    from PIL import Image

    def copy(rel):
        target = dest / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src / rel, target)

    manifest = json.loads((src / 'manifest.json').read_text())
    for state in manifest['states']:
        for frame in state['runtime_frames']:
            copy(frame)
        layerfile = src / state['id'] / 'layers.json'
        if not layerfile.exists():
            continue
        spec = json.loads(layerfile.read_text())
        base = spec['base']
        paths = []
        if isinstance(base, dict):
            gif = Image.open(src / base['gif'])
        for i, overlays in enumerate(spec['overlay_frames']):
            if isinstance(base, dict):
                idx = base['indices'][i]
                path = Path('bases') / Path(base['gif']).stem / f'{idx}.webp'
                if not (dest / path).exists():
                    gif.seek(idx)
                    im = gif.convert('RGBA')
                    scale = base['scale'] * 300 / 1024
                    im = im.resize(tuple(round(n * scale) for n in im.size), Image.Resampling.LANCZOS)
                    canvas = Image.new('RGBA', (300, 300))
                    canvas.alpha_composite(im, tuple(round(n * 300 / 1024) for n in base['offset']))
            else:
                path = Path('bases/alarm') / f'{i}.webp'
                canvas = Image.open(src / base[i]).convert('RGBA').resize((300, 300), Image.Resampling.LANCZOS)
            if not (dest / path).exists():
                (dest / path).parent.mkdir(parents=True, exist_ok=True)
                canvas.save(dest / path, lossless=True)
            paths.append(str(path))
            for item in overlays:
                copy(item['asset'])
        state.update(baseFrames=paths, overlays=spec['overlay_frames'])
    (dest / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False))


def has_pillow() -> bool:
    try:
        import PIL  # noqa: F401
        return True
    except ImportError:
        return False


if env_src:
    if not (hd_src / 'manifest.json').is_file():
        sys.exit(f'错误：KANSHAN_ASSETS_DIR 中未找到 manifest.json：{hd_src}')
    pack_from_hd(hd_src)
    if (runtime_src / 'ui').is_dir():
        shutil.copytree(runtime_src / 'ui', dest / 'ui', dirs_exist_ok=True)
elif (runtime_src / 'manifest.json').is_file():
    shutil.copytree(runtime_src, dest, dirs_exist_ok=True)
elif (hd_src / 'manifest.json').is_file() and has_pillow():
    pack_from_hd(hd_src)
    if (runtime_src / 'ui').is_dir():
        shutil.copytree(runtime_src / 'ui', dest / 'ui', dirs_exist_ok=True)
else:
    sys.exit(
        '错误：未找到运行素材目录。请将 KANSHAN_RUNTIME_RESOURCES 指向已获授权的 V0.7.1 运行素材目录，'
        '或将完整素材包 kanshan_pet_assets_v1.0 放到上一级目录（并安装 Pillow）。'
    )

config_src = here / 'Config'
if config_src.is_dir():
    shutil.copytree(config_src, dest / 'Config', dirs_exist_ok=True)
else:
    sys.exit(f'错误：未找到经济配置目录：{config_src}')

candidate = os.environ.get('KANSHAN_V07_CANDIDATE') == '1'
if candidate:
    samples = Path(os.environ.get('KANSHAN_CO_STUDY_ASSETS', here / 'CoStudyResources'))
    if not (samples / 'manifest.json').is_file():
        sys.exit('缺少共学运行素材，请将 KANSHAN_CO_STUDY_ASSETS 指向素材仓 co_study/v1/runtime。')
    shutil.copytree(samples, dest / 'CoStudy', dirs_exist_ok=True,
                    ignore=shutil.ignore_patterns('staging.json', '.env', '.env.*', '.dev.vars', '.dev.vars.*'))
    url = os.environ.get('KANSHAN_CO_STUDY_URL', '').strip()
    key = os.environ.get('KANSHAN_CO_STUDY_PUBLIC_KEY', '').strip()
    if url or key:
        try:
            endpoint = urlsplit(url)
            valid_address = (
                endpoint.scheme == 'https'
                and (endpoint.hostname or '').endswith('.supabase.co')
                and endpoint.path in ('', '/') and endpoint.port is None
                and endpoint.username is None and endpoint.password is None
                and not endpoint.query and not endpoint.fragment
            )
        except ValueError:
            valid_address = False
        claims = {}
        try:
            _, body, _ = key.split('.')
            claims = json.loads(base64.urlsafe_b64decode(body + '=' * (-len(body) % 4)))
        except (ValueError, TypeError, binascii.Error):
            pass
        public_key = key.startswith('sb_publishable_') or (
            isinstance(claims, dict) and claims.get('role') == 'anon'
        )
        if not valid_address or not public_key:
            sys.exit('共学配置需要独立 Supabase 项目的 HTTPS 根地址和 publishable/anon key。')
        (dest / 'CoStudy' / 'staging.json').write_text(
            json.dumps({'url': url.rstrip('/'), 'publicKey': key}), encoding='utf-8'
        )

debug = sys.argv[2] == 'debug'
branded = len(sys.argv) > 3
name = sys.argv[3] if branded else '刘看山桌宠' + ('调试版' if debug else '')
default_bundle_id = ('local.kanshan.pet.v07.candidate' if candidate else 'local.kanshan.pet') + ('.debug' if debug else '')
bundle_id = os.environ.get('KANSHAN_BUNDLE_ID') or default_bundle_id
info = dict(
    CFBundleName=name,
    CFBundleDisplayName=name,
    CFBundleExecutable='KanshanPet',
    CFBundleIdentifier=bundle_id,
    CFBundleVersion='701',
    CFBundleShortVersionString='0.7.1',
    NSAppleEventsUsageDescription='读取 Chrome 活动网址以执行本次任务的网站白名单。',
    CFBundlePackageType='APPL',
    LSUIElement=not branded,
    KanshanAllowLoginSkip=os.environ.get('KANSHAN_ALLOW_LOGIN_SKIP', '1') == '1',
    LSMinimumSystemVersion='13.0',
    NSHighResolutionCapable=True,
    KanshanSearchEdition='Pages',
)
for variable, plist_key, route in (
    ('KANSHAN_PAGES_SEARCH_URL', 'KanshanPagesSearchURL', '/api/search'),
    ('KANSHAN_PAGES_ANSWER_URL', 'KanshanPagesAnswerURL', '/api/answer'),
):
    value = os.environ.get(variable, '').strip()
    if not value:
        continue
    try:
        endpoint = urlsplit(value)
        valid_address = (
            endpoint.scheme == 'https'
            and (endpoint.hostname or '').endswith('.pages.dev')
            and endpoint.path == route and endpoint.port is None
            and endpoint.username is None and endpoint.password is None
            and not endpoint.query and not endpoint.fragment
        )
    except ValueError:
        valid_address = False
    if not valid_address:
        sys.exit(f'{variable} 需要独立开发 Pages 项目的 HTTPS 地址及 {route} 路径。')
    info[plist_key] = value
if os.environ.get('KANSHAN_APP_ICON'):
    icon = Path(os.environ['KANSHAN_APP_ICON']).expanduser()
    with icon.open('rb') as source:
        if source.read(4) != b'icns':
            sys.exit('KANSHAN_APP_ICON 必须为有效的 .icns 图标。')
    shutil.copyfile(icon, dest / 'AppIcon.icns')
    info['CFBundleIconFile'] = 'AppIcon.icns'
with (dest.parent / 'Info.plist').open('wb') as f:
    plistlib.dump(info, f)
