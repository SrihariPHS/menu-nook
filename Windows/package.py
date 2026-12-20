"""Build a portable x64 Windows app without installing anything on the target."""
import hashlib,os,shutil,subprocess,sys,urllib.request,zipfile
from pathlib import Path
base=Path(__file__).resolve().parent
dist=base.parent/'build/windows'
dist.mkdir(exist_ok=True,parents=True)
bundle=dist/'Nook-Windows'
runtime=bundle/'runtime'
cache=dist/'windows-deps'
cache.mkdir(exist_ok=True)

embed=cache/'python-3.13.17-embed-amd64.zip'
if not embed.exists():
    urllib.request.urlretrieve('https://www.python.org/ftp/python/3.13.17/'+embed.name,embed)
if hashlib.sha256(embed.read_bytes()).hexdigest()!='9e35319bffedab8b36ad44d8f377cb4f1733bcec257a0b6d04d94f01486ddb38':
    raise RuntimeError('Embedded Python integrity check failed')
if runtime.exists():shutil.rmtree(runtime)
runtime.mkdir(parents=True)
with zipfile.ZipFile(embed) as archive:archive.extractall(runtime)
site=runtime/'Lib/site-packages'
subprocess.run([sys.executable,'-m','pip','install','--no-compile','--no-deps','--only-binary=:all:',
    '--require-hashes','--platform','win_amd64','--python-version','3.13','--target',str(site),
    '--find-links',str(cache),'-r',str(base/'ui-lock.txt')],check=True)
shutil.rmtree(site/'bin',ignore_errors=True)
(runtime/'python313._pth').write_text('python313.zip\n.\nLib/site-packages\nimport site\n')
for name in ('nook.py','core.py','Nook.png'):shutil.copy(base/name,runtime)
shutil.copy(base/'README.md',bundle/'Start here.txt')
subprocess.run(['go','build','-trimpath','-ldflags=-s -w -H windowsgui','-o',str(bundle/'Nook.exe'),str(base/'launcher.go')],
    env=dict(os.environ,GOOS='windows',GOARCH='amd64',CGO_ENABLED='0'),check=True)
for path in [runtime/'pythonw.exe',site/'PySide6/plugins/platforms/qwindows.dll',site/'PySide6/QtWidgets.pyd',runtime/'nook.py']:
    if not path.is_file():raise RuntimeError(str(path))
print(shutil.make_archive(str(bundle),'zip',dist,bundle.name))
