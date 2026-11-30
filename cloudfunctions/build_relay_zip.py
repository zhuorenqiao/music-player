"""把 lyrics-relay-package 的 index.js + scf_bootstrap 打成可上传的部署包。

用法（在 cloudfunctions/ 目录下）：
    python build_relay_zip.py lyrics-relay-v3.zip

bootstrap 的权限位 / 换行属性从 current-function.zip（上一次线上包）里继承，
否则 SCF 上会因为 scf_bootstrap 不可执行而起不来。
"""

import base64
import os
import sys
import zipfile

src = 'current-function.zip'
new_index = 'lyrics-relay-package/index.js'
bootstrap = 'lyrics-relay-package/scf_bootstrap'
out = sys.argv[1] if len(sys.argv) > 1 else 'lyrics-relay-v3.zip'

old = zipfile.ZipFile(src)
boot_info = old.getinfo('scf_bootstrap')

with zipfile.ZipFile(out, 'w', compression=zipfile.ZIP_DEFLATED) as z:
    zi = zipfile.ZipInfo('index.js')
    zi.create_system = 0
    zi.create_version = 20
    zi.extract_version = 20
    zi.external_attr = 0
    zi.date_time = (1980, 1, 1, 0, 0, 0)
    zi.compress_type = zipfile.ZIP_DEFLATED
    with open(new_index, 'rb') as f:
        z.writestr(zi, f.read())

    zi = zipfile.ZipInfo('scf_bootstrap')
    zi.create_system = boot_info.create_system
    zi.create_version = boot_info.create_version
    zi.extract_version = boot_info.extract_version
    zi.external_attr = boot_info.external_attr
    zi.date_time = boot_info.date_time
    zi.extra = boot_info.extra
    zi.compress_type = zipfile.ZIP_DEFLATED
    with open(bootstrap, 'rb') as f:
        z.writestr(zi, f.read())

z = zipfile.ZipFile(out)
print('testzip', z.testzip())
for i in z.infolist():
    print(i.filename, i.create_version, i.create_system, oct(i.external_attr >> 16), i.extra)
print('zip', os.path.getsize(out))
