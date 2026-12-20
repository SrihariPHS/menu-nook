import ctypes,json,os,sys,time,math,subprocess
from pathlib import Path
from urllib.parse import quote_plus
from PySide6.QtCore import Qt,QTimer,QSettings,QUrl,QPoint
from PySide6.QtGui import QIcon,QDesktopServices,QShortcut,QKeySequence,QCursor
from PySide6.QtWidgets import (QApplication,QWidget,QPushButton,QLabel,QLineEdit,QVBoxLayout,
    QHBoxLayout,QListWidget,QSystemTrayIcon,QMenu,QStyle)
from PySide6.QtNetwork import QLocalSocket,QLocalServer
from core import command

STYLE="""
QWidget {font: 15px 'Segoe UI';color:#f6f6fa;background:transparent}
#island {background:#111114;border:1px solid #343438;border-radius:22px}
QPushButton {border:0;border-radius:12px;padding:9px 13px;background:#27272b;font-weight:500}
QPushButton:hover {background:#38383e}
#pill {background:transparent;color:#ffcb83;padding:3px 12px;font-weight:600}
#flick {color:#6de6dc;background:#183334}
#hint {color:#b7b7c0;font-size:13px}
#heading {font-weight:600;font-size:18px}
QLineEdit {background:#232327;border:1px solid #39393e;border-radius:14px;padding:12px;font-size:17px}
QLineEdit:focus {border-color:#897459}
QListWidget {border:0;outline:0}
QScrollBar:vertical {width:5px;background:transparent}
QScrollBar::handle:vertical {background:#505055;border-radius:2px;min-height:18px}
QScrollBar::add-line:vertical,QScrollBar::sub-line:vertical {height:0}
QListWidget::item {padding:8px;border-radius:9px}
QListWidget::item:selected {background:#36363a}
QMenu {background:#202024;padding:7px}
QMenu::item {padding:7px 16px}
QMenu::item:selected {background:#414147}
"""
def button(text,action,name=''):
    b=QPushButton(text);b.setObjectName(name);b.clicked.connect(lambda:action());return b

def applications():
    result={}
    for root in ('APPDATA','PROGRAMDATA'):
        if not os.getenv(root):continue
        folder=Path(os.environ[root])/'Microsoft/Windows/Start Menu/Programs'
        for item in folder.rglob('*.lnk'):
            if not item.stem.lower().startswith(('uninstall','remove ')):
                result.setdefault(item.stem.casefold(),item)
    system=Path(os.environ.get('SystemRoot','C:/Windows'))/'System32'
    for name,exe in [('calculator','calc.exe'),('notepad','notepad.exe'),('paint','mspaint.exe'),('task manager','Taskmgr.exe')]:
        if (system/exe).is_file():result.setdefault(name,system/exe)
    return result

class Island(QWidget):
    def __init__(self,settings=None):
        super().__init__(None,Qt.Tool|Qt.FramelessWindowHint|Qt.WindowStaysOnTopHint)
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.setWindowTitle('Nook')
        self.store=settings or QSettings('Nook','Windows')
        self.entries=json.loads(self.store.value('entries','[]'))
        self.deadline=float(self.store.value('deadline',0))
        self.clock=QTimer(self);self.clock.setSingleShot(True);self.clock.timeout.connect(self.tick)
        self.page='home';self.opened=False;self.apps=None;self.clips=[]
        self.link=None
        self.awake=False
        self.files=[]
        self.setAcceptDrops(True)
        layout=QVBoxLayout(self);layout.setContentsMargins(0,0,0,0)
        shell=QWidget();shell.setObjectName('island');layout.addWidget(shell)
        stack=QVBoxLayout(shell);stack.setContentsMargins(8,4,8,4);stack.setSpacing(0)
        self.pill=button('Nook',self.toggle,'pill');self.pill.setFixedHeight(36);stack.addWidget(self.pill)
        self.body=QWidget();stack.addWidget(self.body)
        box=QVBoxLayout(self.body);box.setContentsMargins(10,4,10,14);box.setSpacing(12)
        self.field=QLineEdit();self.field.setMaxLength(1400)
        self.field.setPlaceholderText('Open an app, type 15m, or ask Flick…')
        self.field.returnPressed.connect(self.submit);box.addWidget(self.field)
        tools=QHBoxLayout();box.addLayout(tools)
        for title,action in [('Timer',lambda:self.prefill('timer ')),('Plan',lambda:self.view('plan')),('Clips',lambda:self.view('clips')),('Flick',self.ask)]:
            tools.addWidget(button(title,action,title.lower()))
        head=QHBoxLayout();box.addLayout(head)
        self.heading=QLabel();self.heading.setObjectName('heading');head.addWidget(self.heading,1)
        self.home=button('Home',lambda:self.view('home'));head.addWidget(self.home)
        self.tray_files=button('Tray',lambda:self.view('files'));head.addWidget(self.tray_files)
        self.keep=button('Stay awake',self.toggle_awake);head.addWidget(self.keep)
        self.items=QListWidget();self.items.itemActivated.connect(self.activate_item);box.addWidget(self.items)
        self.hint=QLabel();self.hint.setObjectName('hint');self.hint.setWordWrap(True);self.hint.setTextFormat(Qt.PlainText);box.addWidget(self.hint)
        self.actions=QHBoxLayout();box.addLayout(self.actions)
        self.primary=button('',self.primary_action);self.actions.addWidget(self.primary)
        self.clear=button('Clear clips',self.clear_clips);self.actions.addWidget(self.clear)
        self.dismiss=button('Cancel timer',self.cancel_timer);self.actions.addWidget(self.dismiss)
        self.exit=button('Quit',QApplication.quit);self.actions.addWidget(self.exit)
        self.tray=QSystemTrayIcon(QIcon(str(Path(__file__).with_name('Nook.png'))),self)
        self.tray.setToolTip('Nook')
        menu=QMenu(self);menu.addAction('Open Nook',self.expand);menu.addAction('Quit',QApplication.quit)
        self.tray.setContextMenu(menu);self.tray.activated.connect(lambda reason:self.expand() if reason==QSystemTrayIcon.Trigger else None)
        if QSystemTrayIcon.isSystemTrayAvailable():self.tray.show()
        self.escape=QShortcut(QKeySequence('Escape'),self);self.escape.activated.connect(self.fold)
        self.clip_enabled=False
        self.fold();self.tick()
        QApplication.primaryScreen().availableGeometryChanged.connect(self.position)

    def position(self):
        a=QApplication.primaryScreen().availableGeometry()
        self.move(a.center().x()-self.width()//2,a.top()+7)
    def toggle(self):
        if self.opened:self.fold()
        else:self.expand()
    def fold(self):
        self.opened=False;self.body.hide();self.setFixedSize(198,46);self.position();self.tick()
    def expand(self):
        self.opened=True;self.setFixedSize(466,460);self.body.show();self.position()
        self.show();self.raise_();self.activateWindow();self.view(self.page);self.field.setFocus();self.tick()
    def view(self,page):
        self.page=page;self.items.clear()
        self.home.setVisible(page!='home')
        self.tray_files.setVisible(page!='files')
        self.heading.setText(dict(home='Quick actions',plan='Plan',clips='Clipboard',files='File tray')[page])
        self.clear.setVisible(page=='clips' and bool(self.clips))
        self.primary.setText(dict(home='New to-do',plan='Done / restore',files='Remove from tray',clips='Stop history' if self.clip_enabled else 'Enable history')[page])
        if page=='home':
            self.items.addItems(['Start a 5 minute timer','Write a note','Search the web','Open Flick'])
            self.hint.setText('Try “17 × 23”, “todo buy milk” or “open Calculator”.')
        elif page=='plan':
            self.items.addItems([('✓  ' if e['done'] else '•  ' if e['kind']=='todo' else '✎  ')+e['text'] for e in self.entries])
            self.hint.setText('Type “todo …” or “note …”. Double-click a note to copy it.')
        elif page=='files':
            self.items.addItems([p.name for p in self.files])
            self.hint.setText('Drop files onto Nook. Double-click to show in Explorer. Originals stay in place.')
        else:
            self.items.addItems([s[:85].replace('\n',' ') for s in self.clips])
            self.hint.setText('Session only. Copied text may include secrets. Double-click to copy.' if self.clip_enabled else 'Off. Enable to keep the last 20 copied texts in memory.')
    def dragEnterEvent(self,event):
        if event.mimeData().hasUrls():event.acceptProposedAction()
    def dropEvent(self,event):
        for url in event.mimeData().urls():
            if url.isLocalFile():
                path=Path(url.toLocalFile())
                if path not in self.files:self.files.append(path)
        event.setDropAction(Qt.CopyAction);event.accept()
        self.expand();self.view('files')
    def toggle_awake(self):
        if sys.platform!='win32':return
        flags=0x80000000 if self.awake else 0x80000001
        if ctypes.windll.kernel32.SetThreadExecutionState(ctypes.c_uint(flags)):
            self.awake=not self.awake
            self.keep.setText('Awake ✓' if self.awake else 'Stay awake')
        else:self.hint.setText('Windows did not accept the sleep setting.')
    def prefill(self,value):
        self.field.setText(value);self.field.setFocus()
    def primary_action(self):
        if self.page=='home':self.prefill('todo ')
        elif self.page=='files':
            if self.items.currentRow()>=0:self.files.pop(self.items.currentRow());self.view('files')
        elif self.page=='plan':self.activate_item(self.items.currentItem())
        else:
            self.clip_enabled=not self.clip_enabled
            signal=QApplication.clipboard().dataChanged
            if self.clip_enabled:signal.connect(self.clip)
            else:signal.disconnect(self.clip);self.clips.clear()
            self.view('clips')
    def clip(self):
        mime=QApplication.clipboard().mimeData()
        if not mime or not mime.hasText() or any('ExcludeClipboard' in k or 'CanIncludeInClipboardHistory' in k for k in mime.formats()):return
        text=mime.text()
        if not text.strip() or len(text)>8000:return
        self.clips=([text]+[x for x in self.clips if x!=text])[:20]
        if self.opened and self.page=='clips':self.view('clips')
    def clear_clips(self):
        self.clips.clear();self.view('clips')
    def activate_item(self,item):
        if not item:return
        index=self.items.row(item)
        if self.page=='home':
            self.prefill(['5m','note ','search ','flick '][index])
            if index in (0,3):self.submit()
        elif self.page=='files':
            path=self.files[index]
            if path.exists():QDesktopServices.openUrl(QUrl.fromLocalFile(str(path.parent)))
            else:self.hint.setText('That file was moved or removed.')
        elif self.page=='clips':QApplication.clipboard().setText(self.clips[index]);self.fold()
        else:
            e=self.entries[index]
            if e['kind']=='note':QApplication.clipboard().setText(e['text']);self.hint.setText('Copied note.')
            else:e['done']=not e['done'];self.save()
    def save(self):
        self.store.setValue('entries',json.dumps(self.entries));self.view('plan')
    def cancel_timer(self):
        self.deadline=0;self.store.setValue('deadline',0);self.tick()
    def tick(self):
        self.clock.stop()
        left=math.ceil(self.deadline-time.time())
        self.dismiss.setVisible(left>0)
        if self.deadline and left<=0:
            self.deadline=0;self.store.setValue('deadline',0)
            self.tray.showMessage('Nook','Timer finished');QApplication.beep()
            self.pill.setText('Timer finished  ✓');return
        if left>0:
            self.pill.setText(f'◷   {left//60:02}:{left%60:02}    ·    Nook')
            self.clock.start(max(10,int((self.deadline-time.time()-left+1)*1000)+2))
        else:self.pill.setText('●    Nook    ⌃' if self.opened else '●    Nook    ⌄')
    def submit(self):
        try:
            kind,value=command(self.field.text())
            if kind=='flick':self.handoff(value);return
            if kind=='result':self.hint.setText('= '+value);self.field.selectAll();return
            if kind in ('todo','note'):
                if not value:raise ValueError('Type the text after '+kind+'.')
                self.entries.insert(0,dict(kind=kind,text=value,done=False));self.save()
            elif kind=='timer':
                if self.deadline:raise ValueError('Cancel the current timer before starting another.')
                self.deadline=time.time()+value;self.store.setValue('deadline',self.deadline);self.fold()
            elif kind=='open':
                if self.apps is None:self.apps=applications()
                app=self.apps.get(value.casefold())
                if not app:self.apps=None;raise ValueError('No exact Start menu match. Try “search '+value+'” or ask Flick.')
                os.startfile(str(app));self.fold()
            elif kind in ('web','search'):
                if not value:raise ValueError('Enter a search phrase.')
                if not QDesktopServices.openUrl(QUrl(value if kind=='web' else 'https://www.google.com/search?q='+quote_plus(value))):raise ValueError('Could not open the browser.')
                self.fold()
            else:self.view('home')
            self.field.clear()
        except (ArithmeticError,OverflowError,SyntaxError,ValueError,OSError) as e:self.hint.setText(str(e) or 'Check that expression.')
    def ask(self):
        self.handoff(self.field.text().removeprefix('flick ').strip())
    def handoff(self,text):
        if self.link:return
        self.hint.setText('Opening Flick…')
        self.link=QLocalSocket(self)
        sock=self.link
        tries=0
        def finish(message):
            if self.link!=sock:return
            self.link=None;sock.abort();sock.deleteLater()
            if message=='Ready':
                if self.field.text()==original:self.field.clear()
                self.fold()
            else:self.hint.setText(message)
        original=self.field.text()
        def attempt():
            nonlocal tries
            if self.link!=sock:return
            tries+=1
            sock.connectToServer('Flick.Desktop.Drafts.v1')
        def error(*_):
            if self.link!=sock:return
            if tries==1:
                app=Path(os.environ.get('LOCALAPPDATA',''))/'Programs/Flick/Flick.exe'
                if not app.is_absolute() or not app.is_file():finish('Start Flick or install it first. Your draft is still here.');return
                try:subprocess.Popen([str(app)])
                except OSError:finish('Could not open Flick.');return
            if tries>=24:finish('Flick is unavailable. Your draft is still here.')
            else:QTimer.singleShot(250,self,attempt)
        def read():
            if sock.canReadLine():
                finish('Ready' if bytes(sock.readLine()).strip()==b'Ready' else 'Flick is busy or has a draft. Finish that first.')
        sock.connected.connect(lambda:sock.write(json.dumps({'draft':text},ensure_ascii=False).encode()+b'\n'))
        sock.readyRead.connect(read);sock.errorOccurred.connect(error)
        QTimer.singleShot(8500,self,lambda:finish('Flick did not respond.'))
        attempt()

if __name__=='__main__':
    app=QApplication(sys.argv);app.setQuitOnLastWindowClosed(False);app.setStyle('Fusion');app.setStyleSheet(STYLE)
    instance=QLocalServer();instance.setSocketOptions(QLocalServer.UserAccessOption)
    if not instance.listen('Nook.Windows.Island.v1'):
        existing=QLocalSocket();existing.connectToServer('Nook.Windows.Island.v1')
        if existing.waitForConnected(500):sys.exit(0)
    nook=Island();instance.newConnection.connect(nook.expand);nook.show()
    sys.exit(app.exec())
