import hashlib, json, pathlib
app=json.loads(pathlib.Path('app/appinfo.json').read_text())
package=pathlib.Path(app['id']+'_'+app['version']+'_all.ipk')
base='https://github.com/RF1705/Bluetooth-HID-Fix'
download=base+'/releases/download/v'+app['version']+'/'
manifest=dict(id=app['id'],version=app['version'],type=app['type'],title=app['title'],appDescription=app['appDescription'],iconUri='https://raw.githubusercontent.com/RF1705/Bluetooth-HID-Fix/v'+app['version']+'/assets/icon160.png',sourceUrl=base,rootRequired=True,ipkUrl=download+package.name,ipkHash={'sha256':hashlib.sha256(package.read_bytes()).hexdigest()},ipkSize=package.stat().st_size)
pathlib.Path(app['id']+'.manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
