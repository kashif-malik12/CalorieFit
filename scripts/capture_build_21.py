import pathlib
import re
import subprocess
import time
import xml.etree.ElementTree as ET

PACKAGE = 'com.caloriefit.app'

def adb(*args, data=None):
    return subprocess.check_output(['adb', *args], input=data)

def tap(*labels):
    for _ in range(4):
        adb('shell', 'uiautomator', 'dump', '/sdcard/window.xml')
        root = ET.fromstring(adb('exec-out', 'cat', '/sdcard/window.xml'))
        for node in root.iter('node'):
            for attr in ('text', 'content-desc'):
                label = node.get(attr, '').splitlines()[0:1]
                if label and label[0].strip().lower() in labels:
                    x1, y1, x2, y2 = map(int, re.findall(r'\d+', node.get('bounds')))
                    if x2 > x1 and y2 > y1:
                        adb('shell', 'input', 'tap', str((x1+x2)//2), str((y1+y2)//2))
                        time.sleep(2)
                        return
        time.sleep(1)
    raise ValueError(f'Visible element unavailable: {labels}')

def try_tap(*labels):
    try:
        tap(*labels)
        return True
    except ValueError as exc:
        print(exc, flush=True)
        return False

def capture(folder, name):
    data = adb('exec-out', 'screencap', '-p')
    if not data.startswith(b'\x89PNG\r\n\x1a\n'):
        raise ValueError('Invalid Android screenshot')
    (folder / f'{name}.png').write_bytes(data)

adb('shell', 'wm', 'size', '1080x1920')
adb('shell', 'wm', 'density', '440')
adb('shell', 'settings', 'put', 'global', 'sysui_demo_allowed', '1')
adb('shell', 'am', 'broadcast', '-a', 'com.android.systemui.demo', '-e', 'command', 'enter')
adb('shell', 'am', 'broadcast', '-a', 'com.android.systemui.demo', '-e', 'command', 'clock', '-e', 'hhmm', '0941')
adb('install', 'build/app/outputs/flutter-apk/app-debug.apk')
activity = adb('shell', 'cmd', 'package', 'resolve-activity', '--brief', PACKAGE).decode().strip().splitlines()[-1]
if not activity.startswith(PACKAGE + '/'):
    raise ValueError(activity)
for language, locale in [('en', 'en-US'), ('fr', 'fr-FR')]:
    folder = pathlib.Path('captures') / locale
    folder.mkdir(parents=True, exist_ok=True)
    adb('shell', 'am', 'force-stop', PACKAGE)
    prefs = f'<map><string name="flutter.app_language_code">{language}</string><boolean name="flutter.onboarding_wizard_completed" value="true" /></map>'
    adb('shell', '-T', f"run-as {PACKAGE} sh -c 'mkdir -p shared_prefs && cat > shared_prefs/FlutterSharedPreferences.xml'", data=prefs.encode())
    adb('shell', 'am', 'start', '-W', '-n', activity)
    time.sleep(9)
    capture(folder, '01-diary')
    if try_tap('add food', 'ajouter un aliment'):
        capture(folder, '02-food-search')
        adb('shell', 'input', 'keyevent', '4')
        time.sleep(1)
    if try_tap('fasting', 'jeûne'):
        capture(folder, '03-fasting')
    if try_tap('analytics', 'analyses', 'statistiques'):
        capture(folder, '04-analytics')
