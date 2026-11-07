#!/usr/bin/env python3
"""Controles locales de alcance; no conecta a Supabase ni compila artefactos."""
import hashlib,json,re,subprocess
from pathlib import Path
BASE='44f703b8c88bd3a1405f3d63cd875607d5e6360f'

def git(*args):return subprocess.check_output(['git',*args],text=True)

def main():
    checks={}
    current={str(p):p.read_text() for p in Path('lib').rglob('*.dart')}
    original={p:git('show',BASE+':'+p) for p in git('ls-tree','-r','--name-only',BASE,'lib').splitlines() if p.endswith('.dart')}
    def contracts(files,kind):
        return {m.group(1) for text in files.values() for m in re.finditer(r'\.'+kind+r'\(\s*[\'"]([^\'"]+)',text)}
    checks['no_new_rpc_names']=not(contracts(current,'rpc')-contracts(original,'rpc'))
    checks['no_new_table_names']=not(contracts(current,'from')-contracts(original,'from'))
    checks['version_017_code10']='version: 0.1.7+10' in Path('pubspec.yaml').read_text()
    changed=set(git('diff','--name-only',BASE).splitlines()) | set(git('ls-files','--others','--exclude-standard').splitlines())
    protected=['android/','lib/sky/','lib/features/auth/','lib/features/notificaciones/','lib/config/','supabase/']
    checks['protected_sources_unchanged']=not any(p.startswith(tuple(protected)) for p in changed)
    checks['dependency_lock_unchanged']='pubspec.lock' not in changed
    pending=['aplicar_correccion_establecimiento','correcciones_aplicadas','moderar_estado_establecimiento','ProponerCorreccion','RevisarCorreccionDialog']
    checks['undeployed_contracts_absent_from_client']=all(not any(name in text for text in current.values()) for name in pending)
    service=Path('lib/features/solicitudes_establecimientos/services/solicitud_establecimiento_service.dart').read_text()
    checks['manual_payload_preserved']="{'descripcion_solicitud': texto}" in service and "['cambios']" not in service
    checks['release_identity_preserved']='applicationId = "com.cercly.cercly"' in Path('android/app/build.gradle.kts').read_text()
    checks['no_tracked_local_secrets']=not any(re.search(r'(^|/)(?:key\.properties|\.env(?:\..*)?|supabase\.(?:local|staging\.local|remote)\.json)$|\.(?:jks|keystore|p12|pfx)$',p) for p in git('ls-files').splitlines())
    protected_hashes={p:hashlib.sha256(Path(p).read_bytes()).hexdigest() for p in original if p.startswith(('lib/sky/','lib/features/auth/','lib/features/notificaciones/','lib/config/'))}
    result={'base':BASE,'network_used':False,'apk_generated':False,'checks_passed':sum(checks.values()),'checks_failed':sum(not x for x in checks.values()),'checks':checks,'protected_source_hash_count':len(protected_hashes),'limitations':['Textual contract scan complements tests; it does not query the current remote schema.','No APK was built; merged manifest and physical update must be verified after build authorization.']}
    print(json.dumps(result,indent=2))
    if not all(checks.values()):raise SystemExit(1)

if __name__=='__main__':main()
