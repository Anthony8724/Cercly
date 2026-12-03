-- Corrige la supresión de cuentas tras la monetización.
--
-- 20261126022222 (difusión patrocinada) y 20261128085703 (QA de Billing por
-- USB) crearon cuatro FK hacia auth.users con ON DELETE CASCADE que no se
-- registraron en la lista cerrada de referencias de identidad. Con ellas,
-- cercly_account_private.tiene_dependencias() devuelve verdadero para TODAS
-- las cuentas y cada eliminación pasa a revisión manual.
--
-- Las cuatro tablas guardan datos personales del propio usuario (preferencias,
-- instalaciones y entregas de difusión; tester del laboratorio USB): deben
-- suprimirse con la cuenta, como ya indican sus FK en cascada. Se copia la
-- definición vigente de 20261120034446_controles_ugc_cercly.sql y se añaden
-- esas cuatro filas. Sin cambios de datos ni de permisos.
--
-- Orden de despliegue (03/12/2026). Esta migración no está aplicada en ningún
-- entorno remoto, y Producción recibirá antes las de calificaciones
-- (20261203090000), aunque su versión sea posterior. Por eso la lista incluye
-- también las 2 filas de calificaciones y es IDÉNTICA a la de 20261203090000:
-- da igual cuál de las dos se aplique la última. Una fila cuya tabla aún no
-- existe nunca coincide con pg_constraint, así que es inocua. Toda redefinición
-- futura debe partir de esta lista y mantener ambas copias iguales.

begin;

create or replace function cercly_account_private.es_referencia_identidad_plataforma(p_constraint oid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists (
  select 1 from pg_catalog.pg_constraint c
  join pg_catalog.pg_class t on t.oid=c.conrelid
  join pg_catalog.pg_namespace n on n.oid=t.relnamespace
  join (values
    ('auth','identities','identities_user_id_fkey','user_id','c'),
    ('auth','mfa_factors','mfa_factors_user_id_fkey','user_id','c'),
    ('auth','mfa_recovery_code_sets','mfa_recovery_code_sets_user_id_fkey','user_id','c'),
    ('auth','oauth_authorizations','oauth_authorizations_user_id_fkey','user_id','c'),
    ('auth','oauth_consents','oauth_consents_user_id_fkey','user_id','c'),
    ('auth','one_time_tokens','one_time_tokens_user_id_fkey','user_id','c'),
    ('auth','scim_users','scim_users_user_id_fkey','user_id','n'),
    ('auth','sessions','sessions_user_id_fkey','user_id','c'),
    ('auth','webauthn_challenges','webauthn_challenges_user_id_fkey','user_id','c'),
    ('auth','webauthn_credentials','webauthn_credentials_user_id_fkey','user_id','c'),
    ('cercly_account_private','planes_supresion','planes_supresion_revisor_id_fkey','revisor_id','c'),
    ('cercly_account_private','planes_supresion','planes_supresion_sujeto_id_fkey','sujeto_id','c'),
    ('cercly_account_private','sujetos_qa_supresion','sujetos_qa_supresion_usuario_id_fkey','usuario_id','c'),
    ('cercly_rutas_privado','rutas_limites_usuarios','rutas_limites_usuarios_usuario_id_fkey','usuario_id','c'),
    ('cercly_ugc_privado','aceptaciones','aceptaciones_usuario_id_fkey','usuario_id','c'),
    ('cercly_ugc_privado','bloqueos','bloqueos_usuario_id_fkey','usuario_id','c'),
    ('cercly_ugc_privado','bloqueos','bloqueos_bloqueado_id_fkey','bloqueado_id','c'),
    ('cercly_ugc_privado','denuncias','denuncias_denunciante_id_fkey','denunciante_id','n'),
    ('cercly_ugc_privado','denuncias','denuncias_responsable_id_fkey','responsable_id','n'),
    ('cercly_ugc_privado','retirados','retirados_responsable_id_fkey','responsable_id','n'),
    ('cercly_ugc_privado','revisiones','revisiones_revisor_id_fkey','revisor_id','n'),
    ('cercly_difusion_privado','preferencias','preferencias_usuario_fkey','usuario','c'),
    ('cercly_difusion_privado','instalaciones','instalaciones_usuario_fkey','usuario','c'),
    ('cercly_difusion_privado','entregas','entregas_usuario_fkey','usuario','c'),
    ('cercly_comercial_privado','play_usb_piloto','play_usb_piloto_tester_fkey','tester','c'),
    ('cercly_calificaciones_privado','calificaciones','calificaciones_usuario_id_fkey','usuario_id','c'),
    ('cercly_calificaciones_privado','moderacion','moderacion_actor_id_fkey','actor_id','n')
  ) known(schema_name,table_name,constraint_name,column_name,delete_action)
   on n.nspname=known.schema_name and t.relname=known.table_name and c.conname=known.constraint_name
  where c.oid=p_constraint and c.contype='f' and c.convalidated
   and c.confrelid='auth.users'::regclass and c.confdeltype::text=known.delete_action
   and c.conkey=array[(select a.attnum::smallint from pg_catalog.pg_attribute a
     where a.attrelid=c.conrelid and a.attname=known.column_name and not a.attisdropped)]
   and c.confkey=array[(select a.attnum::smallint from pg_catalog.pg_attribute a
     where a.attrelid=c.confrelid and a.attname='id' and not a.attisdropped)]
 );
$$;
revoke all on function cercly_account_private.es_referencia_identidad_plataforma(oid)
  from public, anon, authenticated, service_role;


commit;
