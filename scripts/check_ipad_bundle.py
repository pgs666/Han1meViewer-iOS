"""Validate the built app, not the source plist (Xcode/signers can change it)."""
import plistlib
import sys
from pathlib import Path


def check(app):
    with (app / 'Info.plist').open('rb') as f:
        info = plistlib.load(f)
    if set(info.get('UIDeviceFamily', ())) != {1, 2}:
        raise ValueError('Expected native iPhone and iPad device families')
    if any(info.get(k) for k in ('UIRequiresFullScreen', 'UIRequiresFullScreen~ipad')):
        raise ValueError('iPad full-screen compatibility mode must not be enabled')
    orientations = {'UIInterfaceOrientation' + suffix for suffix in
                    ('Portrait', 'PortraitUpsideDown', 'LandscapeLeft', 'LandscapeRight')}
    if not orientations.issubset(info.get('UISupportedInterfaceOrientations~ipad', ())):
        raise ValueError('Missing supported iPad orientations')
    name = info.get('UILaunchStoryboardName~ipad', info.get('UILaunchStoryboardName'))
    if not name or not any(p.is_dir() for p in app.glob(f'**/{name}.storyboardc')):
        raise ValueError('Missing compiled launch storyboard')


if __name__ == '__main__':
    check(Path(sys.argv[1]))
