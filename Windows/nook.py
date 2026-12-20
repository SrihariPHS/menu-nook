"""Nook for Windows: an island at the top of the screen you can type into at once.

Click it, or press Ctrl+Alt+Space, and type: an app, "25m tea", "17*23", a to-do, a site. Esc folds it.
It mirrors the Mac app's design: black at the top easing into dark glass, no borders, glow or shadow, white text,
colour only for meaning (a timer's orange). Nothing runs while it waits: no polling, one timer for the next event.
"""
import ctypes, json, os, subprocess, sys, threading, time, uuid
from pathlib import Path
from urllib.parse import quote_plus

from PySide6.QtCore import (QAbstractNativeEventFilter, QEasingCurve, QMimeData, QObject, QRectF, QStandardPaths, Qt, QTimer, QUrl,
                            QVariantAnimation, Signal)
from PySide6.QtGui import (QColor, QDesktopServices, QDrag, QFont, QFontMetrics, QGuiApplication, QIcon, QLinearGradient, QPainter,
                           QPainterPath, QRegion)
from PySide6.QtNetwork import QLocalServer, QLocalSocket
from PySide6.QtWidgets import QApplication, QGraphicsOpacityEffect, QLineEdit, QMenu, QSystemTrayIcon, QWidget

import core

WINDOWS = sys.platform == 'win32'
HOTKEY = 'Ctrl+Alt+Space'
ORANGE = QColor(255, 159, 10)
PANEL_W, PANEL_H, ROW_H, TOP = 560, 452, 44, 8
REST_H = 32


def font(size, weight=QFont.Normal):
    f = QFont('Segoe UI Variable Text' if WINDOWS else '')
    f.setPixelSize(size)
    f.setWeight(weight)
    return f


def moves():
    """Windows' "Animation effects" setting. Off means fades only, no growing or sliding."""
    if not WINDOWS:
        return True
    on = ctypes.c_bool(True)
    ctypes.windll.user32.SystemParametersInfoW(0x1042, 0, ctypes.byref(on), 0)
    return bool(on.value)


# MARK: What it keeps

class Store:
    """Everything that survives a quit, in one JSON file in your AppData. Saved a moment after each change."""

    def __init__(self):
        # NOOK_DATA: somewhere else, for checks.
        folder = Path(os.environ.get('NOOK_DATA') or QStandardPaths.writableLocation(QStandardPaths.AppDataLocation) or Path.home() / '.nook')
        folder.mkdir(parents=True, exist_ok=True)
        self.path = folder / 'state.json'
        try:
            self.data = json.loads(self.path.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            self.data = {}
        for key, empty in (('timers', []), ('entries', []), ('files', []), ('habits', {}), ('prefs', {}), ('apps', {})):
            self.data.setdefault(key, empty)
        self.later = QTimer()
        self.later.setSingleShot(True)
        self.later.setInterval(400)
        self.later.timeout.connect(self.write)

    def __getitem__(self, key):
        return self.data[key]

    def changed(self):
        self.later.start()

    def write(self):
        self.later.stop()
        temp = self.path.with_suffix('.tmp')
        temp.write_text(json.dumps(self.data, ensure_ascii=False), encoding='utf-8')
        os.replace(temp, self.path)


# MARK: Apps

def start_menu():
    """Every app in the Start menu: shortcuts, and Store apps by their app id. Off the main thread."""
    found = {}
    for root in ('APPDATA', 'PROGRAMDATA'):
        if os.getenv(root):
            for item in (Path(os.environ[root]) / 'Microsoft/Windows/Start Menu/Programs').rglob('*.lnk'):
                if not item.stem.lower().startswith(('uninstall', 'remove ')):
                    found.setdefault(item.stem, str(item))
    if WINDOWS:
        try:
            out = subprocess.run(['powershell', '-NoProfile', '-NonInteractive', '-Command',
                                  'Get-StartApps | ConvertTo-Json -Compress'], capture_output=True, timeout=20,
                                 creationflags=0x08000000).stdout
            for app in json.loads(out.decode('utf-8', 'ignore') or '[]'):
                if app.get('Name') and app.get('AppID'):
                    found.setdefault(app['Name'], 'shell:AppsFolder\\' + app['AppID'])
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
    return found


def launch(target):
    if target.startswith('shell:'):
        subprocess.Popen(['explorer.exe', target], creationflags=0x08000000 if WINDOWS else 0)
    elif WINDOWS:
        os.startfile(target)
    else:
        QDesktopServices.openUrl(QUrl.fromLocalFile(target))


# MARK: Windows only: a key from anywhere, at login, out of the way of full-screen apps

def user32():
    """user32, with handle types declared: handles are 64-bit and ctypes would otherwise cut them to 32."""
    import ctypes.wintypes as w
    user = ctypes.windll.user32
    if not getattr(user, 'declared', False):
        for name, args, result in (('RegisterHotKey', [w.HWND, ctypes.c_int, w.UINT, w.UINT], w.BOOL),
                                   ('UnregisterHotKey', [w.HWND, ctypes.c_int], w.BOOL),
                                   ('SetForegroundWindow', [w.HWND], w.BOOL),
                                   ('GetWindowRect', [w.HWND, ctypes.POINTER(w.RECT)], w.BOOL),
                                   ('MonitorFromWindow', [w.HWND, w.DWORD], w.HANDLE),
                                   ('GetMonitorInfoW', [w.HANDLE, ctypes.c_void_p], w.BOOL),
                                   ('GetClassNameW', [w.HWND, w.LPWSTR, ctypes.c_int], ctypes.c_int),
                                   ('GetShellWindow', [], w.HWND), ('GetDesktopWindow', [], w.HWND)):
            fn = getattr(user, name)
            fn.argtypes, fn.restype = args, result
        user.SetWinEventHook.restype = w.HANDLE
        user.declared = True
    return user


class Hotkey(QAbstractNativeEventFilter):
    def __init__(self, act, hwnd):
        super().__init__()
        self.act, self.on, self.hwnd = act, False, hwnd
        if WINDOWS:
            # Ctrl+Alt+Space, without repeats.
            self.on = bool(user32().RegisterHotKey(hwnd, 1, 0x0002 | 0x0001 | 0x4000, 0x20))

    def nativeEventFilter(self, kind, message):
        if self.on and bytes(kind) == b'windows_generic_MSG':
            msg = ctypes.wintypes.MSG.from_address(int(message))
            if msg.message == 0x0312 and msg.wParam == 1:
                self.act()
                return True, 0
        return False, 0


RUN_KEY = r'Software\Microsoft\Windows\CurrentVersion\Run'


def launcher():
    exe = Path(sys.executable).resolve().parent.parent / 'Nook.exe'
    return exe if exe.is_file() else None


def at_login(on=None):
    """Whether Nook opens when you sign in; with `on`, sets it."""
    if not WINDOWS:
        return False
    import winreg
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_KEY, 0, winreg.KEY_READ | winreg.KEY_WRITE) as key:
        if on is True and launcher():
            winreg.SetValueEx(key, 'Nook', 0, winreg.REG_SZ, f'"{launcher()}"')
        elif on is False:
            try:
                winreg.DeleteValue(key, 'Nook')
            except OSError:
                pass
        try:
            return bool(winreg.QueryValueEx(key, 'Nook')[0])
        except OSError:
            return False


class Foreground(QObject):
    """Tells when the app in front fills its screen (a game, a film), so the island can step aside. Windows calls
    this when the front window changes; nothing is checked in between."""
    changed = Signal(bool)

    def __init__(self):
        super().__init__()
        self.hook = None
        if not WINDOWS:
            return
        import ctypes.wintypes as w
        proc = ctypes.WINFUNCTYPE(None, w.HANDLE, w.DWORD, w.HWND, w.LONG, w.LONG, w.DWORD, w.DWORD)
        self.callback = proc(lambda *a: self.changed.emit(self.full(a[2])))
        # EVENT_SYSTEM_FOREGROUND, out of context.
        self.hook = user32().SetWinEventHook(3, 3, 0, self.callback, 0, 0, 0)

    @staticmethod
    def full(hwnd):
        import ctypes.wintypes as w
        user = user32()
        if not hwnd or hwnd in (user.GetShellWindow(), user.GetDesktopWindow()):
            return False
        r = w.RECT()
        user.GetWindowRect(hwnd, ctypes.byref(r))
        monitor = user.MonitorFromWindow(hwnd, 2)

        class Info(ctypes.Structure):
            _fields_ = [('size', w.DWORD), ('monitor', w.RECT), ('work', w.RECT), ('flags', w.DWORD)]
        info = Info()
        info.size = ctypes.sizeof(Info)
        user.GetMonitorInfoW(monitor, ctypes.byref(info))
        m = info.monitor
        cls = ctypes.create_unicode_buffer(64)
        user.GetClassNameW(hwnd, cls, 64)
        return cls.value not in ('Progman', 'WorkerW') and (r.left, r.top, r.right, r.bottom) == (m.left, m.top, m.right, m.bottom)


def stay_awake(on):
    if WINDOWS:
        # ES_CONTINUOUS | ES_SYSTEM_REQUIRED: no sleep; the screen can still turn off.
        return bool(ctypes.windll.kernel32.SetThreadExecutionState(ctypes.c_uint(0x80000001 if on else 0x80000000)))
    return True


class Found(QObject):
    """Apps found off the main thread, handed over on it."""
    apps = Signal(dict)


# MARK: Rows

class Row:
    __slots__ = ('title', 'detail', 'act', 'id', 'kind', 'accent', 'remove', 'path')

    def __init__(self, title, detail='', act=None, id='', kind='', accent=False, remove=None, path=None):
        self.title, self.detail, self.act, self.id, self.kind = title, detail, act, id, kind
        self.accent, self.remove, self.path = accent, remove, path


class Rows(QWidget):
    """The list under the line you type on. Drawn in one go; ↑ ↓ choose, Enter does it, Delete takes it away."""
    chosen = Signal(int)

    def __init__(self, parent):
        super().__init__(parent)
        self.rows, self.at, self.press = [], 0, None
        self.setMouseTracking(True)

    def show_rows(self, rows):
        self.rows, self.at = rows, 0
        self.update()

    def step(self, by):
        if self.rows:
            self.at = (self.at + by) % len(self.rows)
            self.update()

    def current(self):
        return self.rows[self.at] if 0 <= self.at < len(self.rows) else None

    def index(self, y):
        i = int(y // ROW_H)
        return i if 0 <= i < len(self.rows) else None

    def mouseMoveEvent(self, e):
        i = self.index(e.position().y())
        if self.press is not None and i is not None and (e.position().toPoint() - self.press).manhattanLength() > 8:
            row = self.rows[self.at]
            if row.path:
                # Files in the tray drag out to wherever you drop them.
                mime = QMimeData()
                mime.setUrls([QUrl.fromLocalFile(row.path)])
                drag = QDrag(self)
                drag.setMimeData(mime)
                self.press = None
                drag.exec(Qt.CopyAction)
                return
        if i is not None and i != self.at:
            self.at = i
            self.update()

    def mousePressEvent(self, e):
        i = self.index(e.position().y())
        if i is not None:
            self.at, self.press = i, e.position().toPoint()
            self.update()

    def mouseReleaseEvent(self, e):
        i = self.index(e.position().y())
        if self.press is not None and i is not None and i == self.at:
            self.chosen.emit(i)
        self.press = None

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        w = self.width()
        for i, row in enumerate(self.rows):
            r = QRectF(0, i * ROW_H, w, ROW_H - 4)
            if i == self.at:
                path = QPainterPath()
                path.addRoundedRect(r, 12, 12)
                p.fillPath(path, QColor(255, 255, 255, 26))
            p.setFont(font(15, QFont.Medium if i == self.at else QFont.Normal))
            p.setPen(ORANGE if row.accent else QColor(255, 255, 255, 240))
            detail_w = 0
            if row.detail:
                p.save()
                p.setFont(font(13))
                fm = QFontMetrics(p.font())
                detail = fm.elidedText(row.detail, Qt.ElideMiddle, int(w * 0.42))
                detail_w = fm.horizontalAdvance(detail) + 18
                p.setPen(QColor(255, 255, 255, 140))
                p.drawText(r.adjusted(0, 0, -14, 0), Qt.AlignRight | Qt.AlignVCenter, detail)
                p.restore()
            fm = QFontMetrics(p.font())
            p.drawText(r.adjusted(14, 0, -detail_w - 14, 0), Qt.AlignLeft | Qt.AlignVCenter,
                       fm.elidedText(row.title, Qt.ElideRight, int(w - detail_w - 28)))


# MARK: The island

class Island(QWidget):
    def __init__(self):
        super().__init__(None, Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint)
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.setWindowTitle('Nook')
        self.setAcceptDrops(True)
        self.store = Store()
        self.migrate()
        self.opened, self.page, self.clips, self.clip_on, self.awake = False, 'home', [], False, False
        self.apps, self.undo, self.done, self.link, self.hidden_for_full = {}, None, None, None, False
        self.shape = QRectF()
        self.grow = QVariantAnimation(self)
        self.grow.valueChanged.connect(self.reshape)
        self.grow.finished.connect(self.settled)
        self.clock = QTimer(self)
        self.clock.setSingleShot(True)
        self.clock.timeout.connect(self.tick)

        self.body = QWidget(self)
        self.body.hide()
        self.fade = QGraphicsOpacityEffect(self.body)
        self.body.setGraphicsEffect(self.fade)
        self.field = QLineEdit(self.body)
        self.field.setFrame(False)
        self.field.setFont(font(18))
        self.field.setPlaceholderText('Type anything: an app, 25m tea, 17*23, a to-do…')
        self.field.setStyleSheet('QLineEdit{background:transparent;color:white;border:0;selection-background-color:rgba(255,255,255,60)}')
        self.field.textChanged.connect(self.typed)
        self.field.installEventFilter(self)
        self.rows = Rows(self.body)
        self.rows.chosen.connect(self.choose)
        self.hint = ''

        self.tray = QSystemTrayIcon(QIcon(str(Path(__file__).with_name('Nook.png'))), self)
        self.tray.setToolTip(f'Nook  ·  {HOTKEY}')
        menu = QMenu()
        menu.addAction(f'Open Nook\t{HOTKEY}', self.open)
        self.login_item = menu.addAction('Open at sign-in', lambda: self.login(not at_login()))
        self.login_item.setCheckable(True)
        menu.addSeparator()
        menu.addAction('Quit Nook', self.quit)
        self.menu = menu
        self.tray.setContextMenu(menu)
        self.tray.activated.connect(lambda why: self.toggle() if why == QSystemTrayIcon.Trigger else None)
        if QSystemTrayIcon.isSystemTrayAvailable():
            self.tray.show()
        if WINDOWS and 'login' not in self.store['prefs']:
            self.store['prefs']['login'] = at_login(True)
            self.store.changed()
        self.login_item.setChecked(at_login())

        self.hotkey = Hotkey(self.toggle, int(self.winId()))
        QApplication.instance().installNativeEventFilter(self.hotkey)
        self.front = Foreground()
        self.front.changed.connect(self.full_screen)
        screen = QGuiApplication.primaryScreen()
        screen.availableGeometryChanged.connect(lambda _: self.place(animated=False))
        self.place(animated=False)
        self.tick()
        cached = self.store['apps']
        self.apps = dict(cached.get('list') or {})
        self.found = Found()
        self.found.apps.connect(self.got_apps)
        if not self.apps or time.time() - cached.get('at', 0) > 86400:
            threading.Thread(target=lambda: self.found.apps.emit(start_menu()), daemon=True).start()
        QApplication.instance().aboutToQuit.connect(self.store.write)

    # MARK: Where and how big

    def migrate(self):
        """Beta 1 and 2 kept a plan and one timer in QSettings."""
        from PySide6.QtCore import QSettings
        old = QSettings('Nook', 'Windows')
        if old.value('migrated') or self.store['entries']:
            return
        for e in json.loads(old.value('entries', '[]') or '[]'):
            self.store['entries'].append(dict(id=uuid.uuid4().hex[:8], kind=e.get('kind', 'todo'), text=e.get('text', ''), done=e.get('done', False)))
        end = float(old.value('deadline', 0) or 0)
        if end > time.time():
            self.store['timers'].append(dict(id=uuid.uuid4().hex[:8], name='', end=end, length=end - time.time()))
        old.setValue('migrated', True)
        self.store.changed()

    def screen_rect(self):
        return QGuiApplication.primaryScreen().availableGeometry()

    def rest_size(self):
        """Small when nothing is happening; as wide as the earliest timer, or what just finished, needs."""
        label = self.rest_label()
        if not label:
            return 132, REST_H
        fm = QFontMetrics(font(13, QFont.DemiBold))
        return max(132, fm.horizontalAdvance(label) + 44), REST_H

    def rest_label(self):
        if self.done:
            return f'{self.done} is done' if self.done != 'Timer' else 'Timer done'
        t = self.next_timer()
        if not t:
            return ''
        left = t['end'] - time.time()
        return core.countdown(left) + (f'  {t["name"]}' if t['name'] else '')

    def place(self, animated=True):
        a = self.screen_rect()
        self.setGeometry(a.center().x() - (PANEL_W + 40) // 2, a.top(), PANEL_W + 40, PANEL_H + TOP + 20)
        self.body.setGeometry(20, TOP, PANEL_W, PANEL_H)
        self.field.setGeometry(22, 14, PANEL_W - 44, 36)
        self.rows.setGeometry(12, 60, PANEL_W - 24, PANEL_H - 60 - 34)
        self.reshape_to(self.target(), animated)
        if not self.hidden_for_full:
            self.show()

    def target(self):
        if self.opened:
            rows = max(1, len(self.rows.rows))
            h = min(PANEL_H, 60 + rows * ROW_H + 40)
            return QRectF(20, TOP, PANEL_W, h)
        w, h = self.rest_size()
        return QRectF(20 + (PANEL_W - w) / 2, TOP, w, h)

    def reshape_to(self, rect, animated=True):
        self.grow.stop()
        if not animated or not moves() or self.shape.isEmpty():
            self.reshape(rect)
            return self.settled()
        opening = rect.width() > self.shape.width()
        self.grow.setStartValue(self.shape)
        self.grow.setEndValue(rect)
        self.grow.setDuration(340 if opening else 200)
        curve = QEasingCurve(QEasingCurve.OutBack if opening else QEasingCurve.OutCubic)
        curve.setOvershoot(0.7)
        self.grow.setEasingCurve(curve)
        # Room to overshoot while it moves; only where it is drawn once it settles.
        self.clearMask()
        self.grow.start()

    def reshape(self, rect):
        self.shape = QRectF(rect)
        self.update()

    def settled(self):
        self.setMask(QRegion(self.shape.toAlignedRect().adjusted(-1, -1, 1, 1)))

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        r = self.shape
        if r.isEmpty():
            return
        path = QPainterPath()
        radius = min(r.height() / 2, 26)
        path.addRoundedRect(r, radius, radius)
        # Black at the top, easing into dark glass.
        g = QLinearGradient(r.topLeft(), r.bottomLeft())
        g.setColorAt(0, QColor(0, 0, 0, 255))
        g.setColorAt(min(1, 40 / max(r.height(), 1)), QColor(0, 0, 0, 250))
        g.setColorAt(1, QColor(22, 22, 26, 236))
        p.fillPath(path, g)
        if not self.opened and r.height() <= REST_H + 1:
            label = self.rest_label()
            p.setFont(font(13, QFont.DemiBold))
            if label:
                p.setPen(ORANGE if self.done or self.next_timer() else Qt.white)
                p.drawText(r, Qt.AlignCenter, label)
            else:
                # A small mark, so it reads as something you can open.
                p.setBrush(QColor(255, 255, 255, 120))
                p.setPen(Qt.NoPen)
                p.drawRoundedRect(QRectF(r.center().x() - 14, r.center().y() - 2, 28, 4), 2, 2)
        elif self.opened and self.hint:
            p.setFont(font(12))
            p.setPen(QColor(255, 255, 255, 130))
            p.drawText(r.adjusted(22, 0, -22, -12), Qt.AlignLeft | Qt.AlignBottom, self.hint)

    # MARK: Open and fold

    def mousePressEvent(self, e):
        if not self.opened and self.shape.contains(e.position()):
            if self.done:
                self.done = None
                self.refresh()
            self.open()

    def toggle(self):
        self.fold() if self.opened else self.open()

    def open(self, page='home'):
        if self.hidden_for_full:
            self.hidden_for_full = False
        self.opened, self.page = True, page
        self.done = None
        self.field.blockSignals(True)
        self.field.clear()
        self.field.blockSignals(False)
        self.refresh(reshape=False)
        self.show()
        self.raise_()
        self.activateWindow()
        if WINDOWS:
            # A window that wasn't in front may not take the keyboard without this.
            user32().SetForegroundWindow(int(self.winId()))
        self.field.setFocus()
        self.body.show()
        self.fade.setOpacity(0)
        self.reshape_to(self.target())
        QTimer.singleShot(90 if moves() else 0, lambda: self.fade.setOpacity(1) if self.opened else None)
        self.tick()

    def fold(self):
        if not self.opened:
            return
        self.opened = False
        self.body.hide()
        self.hint = ''
        self.reshape_to(self.target())
        self.tick()

    def escape(self):
        if self.field.text():
            self.field.clear()
        elif self.page != 'home':
            self.go('home')
        else:
            self.fold()

    def changeEvent(self, e):
        # Clicking anything else folds it, like Esc.
        if e.type() == e.Type.ActivationChange and self.opened and not self.isActiveWindow() and not self.menu.isVisible():
            QTimer.singleShot(120, lambda: self.fold() if not self.isActiveWindow() else None)
        super().changeEvent(e)

    def full_screen(self, full):
        """Out of the way of a full-screen game or film, unless something needs you."""
        self.hidden_for_full = full and not self.opened and not self.done
        self.setVisible(not self.hidden_for_full)

    # MARK: Typing

    def eventFilter(self, obj, e):
        if obj is self.field and e.type() == e.Type.KeyPress:
            key = e.key()
            if key == Qt.Key_Escape:
                self.escape()
                return True
            if key == Qt.Key_Z and e.modifiers() & Qt.ControlModifier and not self.field.text():
                self.take_back()
                return True
            if key in (Qt.Key_Down, Qt.Key_Up):
                self.rows.step(1 if key == Qt.Key_Down else -1)
                return True
            if key in (Qt.Key_Return, Qt.Key_Enter):
                row = self.rows.current()
                if row and row.act:
                    self.remember(row)
                    row.act()
                return True
            if key == Qt.Key_Delete and not self.field.text():
                row = self.rows.current()
                if row and row.remove:
                    row.remove()
                return True
            if key == Qt.Key_Left and not self.field.text() and self.page != 'home':
                self.go('home')
                return True
        return False

    def typed(self, _):
        self.refresh()

    def choose(self, i):
        row = self.rows.rows[i]
        if row.act:
            self.remember(row)
            row.act()

    def remember(self, row):
        text = self.field.text().strip().casefold()
        if text and row.id:
            self.store['habits'][text[:40]] = row.id
            if len(self.store['habits']) > 400:
                self.store['habits'].pop(next(iter(self.store['habits'])))
            self.store.changed()

    def go(self, page):
        self.page = page
        self.field.clear()
        self.refresh()

    def refresh(self, animated=True, reshape=True):
        text = self.field.text().strip()
        try:
            rows = self.find(text) if text else self.page_rows()
            recent = self.undo and time.time() - self.undo[3] < 8 and self.hint.startswith('Deleted')
            self.hint = self.hint if recent else self.page_hint()
        except ValueError as e:
            rows, self.hint = [], str(e)
        self.rows.show_rows(rows[:7] if text else rows[:8])
        if reshape:
            self.reshape_to(self.target(), animated)
        self.update()

    def page_hint(self):
        return {'home': f'Enter to choose  ·  Esc to fold  ·  {HOTKEY} from anywhere',
                'plan': 'Enter ticks it off  ·  Delete removes it  ·  type to add a to-do',
                'clips': 'Enter copies it  ·  Delete removes it',
                'tray': 'Drop files on Nook  ·  Enter opens  ·  drag one out  ·  Delete removes',
                'timers': 'Delete stops it'}[self.page]

    # MARK: What shows

    def page_rows(self):
        go = self.go
        if self.page == 'plan':
            items = sorted(self.store['entries'], key=lambda e: e['done'])
            return [self.entry_row(e) for e in items] or [Row('Nothing to do', 'type a to-do and press Enter')]
        if self.page == 'clips':
            head = [Row('Stop keeping copied text' if self.clip_on else 'Keep what you copy', 'last 20, until Nook quits', self.toggle_clips, 'tool:clips-on')]
            return head + [Row(c.replace('\n', ' ')[:120], '', lambda c=c: self.copy(c), remove=lambda c=c: self.drop_clip(c)) for c in self.clips]
        if self.page == 'tray':
            return [self.file_row(f) for f in self.store['files']] or [Row('Drop files on Nook to keep them here')]
        if self.page == 'timers':
            return [self.timer_row(t) for t in self.store['timers']] or [Row('No timers', 'type 25m tea')]
        rows = [self.timer_row(t) for t in sorted(self.store['timers'], key=lambda t: t['end'])]
        todo = [e for e in self.store['entries'] if e['kind'] == 'todo' and not e['done']][:3]
        rows += [self.entry_row(e) for e in todo]
        rows += [Row('Plan', f'{len([e for e in self.store["entries"] if not e["done"]])} open', lambda: go('plan'), 'tool:plan'),
                 Row('Clipboard', 'on' if self.clip_on else 'off', lambda: go('clips'), 'tool:clips'),
                 Row('Tray', f'{len(self.store["files"])} files' if self.store['files'] else 'drop files here', lambda: go('tray'), 'tool:tray'),
                 Row('Stay awake', 'on' if self.awake else 'off', self.toggle_awake, 'tool:awake')]
        if self.flick_installed():
            rows.append(Row('Ask Flick', 'review the draft in Flick', lambda: self.handoff(''), 'tool:flick'))
        return rows

    def tools(self):
        go = self.go
        found = [('Plan', ['todo', 'to-do', 'notes', 'tasks'], lambda: go('plan'), 'tool:plan'),
                 ('Clipboard', ['clips', 'copied', 'history', 'paste'], lambda: go('clips'), 'tool:clips'),
                 ('Tray', ['files', 'shelf', 'drop'], lambda: go('tray'), 'tool:tray'),
                 ('Timers', ['timer', 'countdown'], lambda: go('timers'), 'tool:timers'),
                 ('Stay awake', ['awake', 'caffeine', 'sleep', 'keep awake'], self.toggle_awake, 'tool:awake'),
                 ('Open at sign-in', ['login', 'startup', 'start up'], lambda: self.login(not at_login()), 'tool:login'),
                 ('Quit Nook', ['exit', 'close nook'], self.quit, 'tool:quit')]
        if self.flick_installed():
            found.append(('Flick', ['ask', 'assistant'], lambda: self.handoff(''), 'tool:flick'))
        return found

    def find(self, text):
        """What typing this offers, best first. A sure command first, then names, then a sentence as a to-do."""
        kind, value = core.command(text)
        first, named = [], []
        if kind == 'timer':
            seconds, name = value
            first.append(Row(f'Start a {core.short(seconds)} timer' + (f' for {name}' if name else ''), 'Enter',
                             lambda s=seconds, n=name: self.start_timer(s, n), 'do:timer', accent=True))
        elif kind == 'result':
            first.append(Row(f'= {value}', 'Enter copies it', lambda: self.copy(value), 'do:sum'))
        elif kind in ('todo', 'note'):
            if value:
                first.append(Row(f'Add {"to-do" if kind == "todo" else "note"}: {value}', '', lambda: self.add(kind, value), f'do:{kind}'))
        elif kind == 'flick':
            first.append(Row(f'Ask Flick: {value}' if value else 'Ask Flick', 'review it in Flick', lambda: self.handoff(value), 'do:flick'))
        elif kind == 'web':
            first.append(Row(f'Open {value.split("://", 1)[1]}', 'in your browser', lambda: self.web(value), 'do:web'))
        elif kind == 'search':
            first.append(Row(f'Search the web for {value}', '', lambda: self.web(value, search=True), 'do:search'))

        query = value if kind == 'open' else text
        habit = self.store['habits'].get(text.casefold()[:40])
        for tool, also, act, id in self.tools():
            s = core.score(query, tool, also)
            if s:
                named.append((s, 0, Row(tool, 'Nook', act, id)))
        for app, target in self.apps.items():
            s = core.score(query, app)
            if s:
                named.append((s, 1, Row(app, 'App', lambda t=target: self.open_app(t), 'app:' + app)))
        for e in self.store['entries']:
            s = core.score(query, e['text'])
            if s and s >= 20:
                named.append((s - 5, 2, self.entry_row(e)))
        for c in self.clips:
            s = core.score(query, c[:200])
            if s and s >= 20:
                named.append((s - 10, 3, Row(c.replace('\n', ' ')[:120], 'copied', lambda c=c: self.copy(c))))
        named.sort(key=lambda n: (-(n[0] + (1000 if n[2].id == habit else 0)), n[1], n[2].title.casefold()))
        sure = [n[2] for n in named if n[0] >= core.SURE or n[2].id == habit]
        guesses = [n[2] for n in named if n[0] < core.SURE and n[2].id != habit]
        task = Row(f'Add to-do: {text}', '', lambda: self.add('todo', text), 'do:todo')
        search = Row(f'Search the web for {text}', '', lambda: self.web(text, search=True), 'do:search')
        if kind == 'open':
            if core.looks_like_a_task(text):
                return first + sure + [task] + guesses + [search]
            return first + sure + guesses + [task, search]
        return first + sure + guesses

    # MARK: Things to do

    def entry_row(self, e):
        mark = '✓  ' if e['done'] else ('○  ' if e['kind'] == 'todo' else '✎  ')
        act = (lambda: self.tick_off(e)) if e['kind'] == 'todo' else (lambda: self.copy(e['text']))
        return Row(mark + e['text'], 'note' if e['kind'] == 'note' else '', act, 'entry:' + e['id'], remove=lambda: self.remove('entries', e, e['text']))

    def file_row(self, path):
        p = Path(path)
        gone = not p.exists()
        return Row(p.name, 'moved or deleted' if gone else str(p.parent), lambda: launch(path) if p.exists() else None,
                   'file:' + path, remove=lambda: self.remove('files', path, p.name), path=None if gone else path)

    def timer_row(self, t):
        left = t['end'] - time.time()
        return Row(f'{t["name"] or "Timer"}', core.clock(left) + ' left', lambda: self.go('timers'), 'timer:' + t['id'],
                   accent=True, remove=lambda: self.remove('timers', t, t['name'] or 'timer'))

    def add(self, kind, text):
        self.store['entries'].insert(0, dict(id=uuid.uuid4().hex[:8], kind=kind, text=text, done=False))
        self.store.changed()
        self.go('plan')

    def tick_off(self, e):
        e['done'] = not e['done']
        self.store.changed()
        self.refresh()

    def remove(self, key, item, name):
        items = self.store[key]
        if item not in items:
            return
        at = items.index(item)
        items.remove(item)
        self.store.changed()
        self.undo = (key, at, item, time.time())
        self.hint = f'Deleted “{name[:40]}”  ·  Ctrl+Z puts it back'
        if key == 'timers':
            self.tick()
        self.refresh()

    def take_back(self):
        if not self.undo or time.time() - self.undo[3] > 30:
            return
        key, at, item, _ = self.undo
        self.store[key].insert(min(at, len(self.store[key])), item)
        self.store.changed()
        self.undo, self.hint = None, ''
        self.tick()
        self.refresh()

    def copy(self, text):
        QApplication.clipboard().setText(text)
        self.hint = 'Copied'
        self.fold()

    def web(self, value, search=False):
        QDesktopServices.openUrl(QUrl('https://www.google.com/search?q=' + quote_plus(value) if search else value))
        self.fold()

    def open_app(self, target):
        try:
            launch(target)
            self.fold()
        except OSError:
            self.hint = 'That app couldn’t be opened.'
            self.update()

    def got_apps(self, found):
        if found:
            self.apps = found
            self.store['apps'] = {'at': time.time(), 'list': found}
            self.store.changed()
            if self.opened and self.field.text():
                self.refresh()

    def toggle_awake(self):
        if stay_awake(not self.awake):
            self.awake = not self.awake
        self.refresh()

    def login(self, on):
        self.store['prefs']['login'] = at_login(on)
        self.login_item.setChecked(self.store['prefs']['login'])
        self.store.changed()
        self.refresh()

    # MARK: Clipboard, only when asked for

    def toggle_clips(self):
        self.clip_on = not self.clip_on
        signal = QApplication.clipboard().dataChanged
        if self.clip_on:
            signal.connect(self.clipped)
        else:
            signal.disconnect(self.clipped)
            self.clips.clear()
        self.refresh()

    def clipped(self):
        mime = QApplication.clipboard().mimeData()
        # Password managers mark what they copy; it is never kept.
        if not mime or not mime.hasText() or any('ExcludeClipboard' in f or 'CanIncludeInClipboardHistory' in f for f in mime.formats()):
            return
        text = mime.text()
        if text.strip() and len(text) <= 8000:
            self.clips = ([text] + [c for c in self.clips if c != text])[:20]
            if self.opened and self.page == 'clips':
                self.refresh()

    def drop_clip(self, c):
        if c in self.clips:
            self.clips.remove(c)
            self.refresh()

    # MARK: Files

    def dragEnterEvent(self, e):
        if e.mimeData().hasUrls():
            e.acceptProposedAction()

    def dropEvent(self, e):
        for url in e.mimeData().urls():
            if url.isLocalFile() and url.toLocalFile() not in self.store['files']:
                self.store['files'].insert(0, url.toLocalFile())
        self.store.changed()
        e.acceptProposedAction()
        self.open('tray')

    # MARK: Timers

    def start_timer(self, seconds, name):
        self.store['timers'].append(dict(id=uuid.uuid4().hex[:8], name=name, end=time.time() + seconds, length=seconds))
        self.store.changed()
        self.fold()
        self.tick()

    def next_timer(self):
        return min(self.store['timers'], key=lambda t: t['end'], default=None)

    def tick(self):
        """One timer, set for the next moment something visible changes: a minute while folded, a second while open
        or in the last minute. With no timer, nothing is scheduled at all."""
        self.clock.stop()
        now = time.time()
        for t in [t for t in self.store['timers'] if t['end'] <= now + 0.05]:
            self.store['timers'].remove(t)
            self.store.changed()
            self.done = t['name'] or 'Timer'
            self.tray.showMessage('Nook', f'{t["name"] or "Your timer"} is done', QSystemTrayIcon.MessageIcon.Information, 8000)
            QApplication.beep()
            if self.hidden_for_full:
                self.full_screen(False)
        t = self.next_timer()
        if t:
            left = t['end'] - now
            if self.opened or left <= 60:
                wait = (left - int(left)) or 1
            else:
                wait = ((left - 60) % 60) or 60
            self.clock.start(max(20, int(min(wait, left) * 1000) + 15))
        if self.opened:
            if self.page in ('home', 'timers') and not self.field.text():
                at = self.rows.at
                self.rows.show_rows(self.page_rows()[:8])
                self.rows.at = min(at, len(self.rows.rows) - 1)
        else:
            self.reshape_to(self.target())
        self.update()

    # MARK: Flick

    def flick_installed(self):
        return WINDOWS and (Path(os.environ.get('LOCALAPPDATA', '')) / 'Programs/Flick/Flick.exe').is_file()

    def handoff(self, text):
        """Puts the words in Flick's box for you to review there. Never sends, calls or approves anything."""
        if self.link:
            return
        self.hint = 'Opening Flick…'
        sock = self.link = QLocalSocket(self)
        tries, original = 0, self.field.text()

        def finish(message):
            if self.link is not sock:
                return
            self.link = None
            sock.abort()
            sock.deleteLater()
            if message == 'Ready':
                if self.field.text() == original:
                    self.field.clear()
                self.fold()
            else:
                self.hint = message
                self.update()

        def attempt():
            nonlocal tries
            if self.link is sock:
                tries += 1
                sock.connectToServer('Flick.Desktop.Drafts.v1')

        def error(*_):
            if self.link is not sock:
                return
            if tries == 1:
                app = Path(os.environ.get('LOCALAPPDATA', '')) / 'Programs/Flick/Flick.exe'
                if not app.is_file():
                    return finish('Install Flick to use this. Your words are still here.')
                try:
                    subprocess.Popen([str(app)])
                except OSError:
                    return finish('Flick couldn’t be opened.')
            if tries >= 24:
                finish('Flick isn’t answering. Your words are still here.')
            else:
                QTimer.singleShot(250, self, attempt)

        def read():
            if sock.canReadLine():
                finish('Ready' if bytes(sock.readLine()).strip() == b'Ready' else 'Flick is busy or has a draft. Finish that first.')
        sock.connected.connect(lambda: sock.write(json.dumps({'draft': text}, ensure_ascii=False).encode() + b'\n'))
        sock.readyRead.connect(read)
        sock.errorOccurred.connect(error)
        QTimer.singleShot(8500, self, lambda: finish('Flick didn’t answer.'))
        attempt()

    def quit(self):
        self.store.write()
        if self.awake:
            stay_awake(False)
        if WINDOWS and self.hotkey.on:
            user32().UnregisterHotKey(self.hotkey.hwnd, 1)
        QApplication.quit()


def main():
    if WINDOWS:
        import ctypes.wintypes  # noqa: F401  (MSG, RECT)
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID('Nook.Windows')
    app = QApplication(sys.argv)
    app.setQuitOnLastWindowClosed(False)
    app.setApplicationName('Nook')
    app.setStyle('Fusion')
    app.setStyleSheet('QMenu{background:#1c1c1f;color:white;padding:6px;border:0}QMenu::item{padding:7px 18px;border-radius:6px}'
                      'QMenu::item:selected{background:rgba(255,255,255,30)}')
    # One Nook at a time: opening it again opens the island.
    instance = QLocalServer()
    instance.setSocketOptions(QLocalServer.UserAccessOption)
    if not instance.listen('Nook.Windows.Island.v2'):
        other = QLocalSocket()
        other.connectToServer('Nook.Windows.Island.v2')
        if other.waitForConnected(500):
            return 0
        QLocalServer.removeServer('Nook.Windows.Island.v2')
        instance.listen('Nook.Windows.Island.v2')
    nook = Island()
    instance.newConnection.connect(nook.open)
    if '--open' in sys.argv:
        QTimer.singleShot(200, nook.open)
    return app.exec()


if __name__ == '__main__':
    sys.exit(main())
