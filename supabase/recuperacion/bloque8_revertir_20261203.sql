-- REVERSIÓN del lote del Bloque 8: 20261203150000, 20261203120000 y 20261203090000.
--
-- NO es una migración: la CLI de Supabase no lee esta carpeta. Solo se ejecuta
-- con autorización expresa del titular, después del respaldo descrito en
-- docs/DESPLIEGUE_BLOQUE8_STAGING.md, y nunca en Producción sin un paquete propio.
--
-- Devuelve el esquema al estado de las 51 migraciones de Producción
-- (comprobado en local con una huella de esquema; ver el documento). Borra los
-- datos nuevos: calificaciones, resumen, traza de moderación, ofertas, sinónimos.
-- Por eso exige que no existan denuncias ni retiros de tipo 'oferta'.
--
-- pg_trgm y unaccent se conservan salvo que antes de ejecutar se fije
--   set cercly.quitar_extensiones = 'si';
-- (solo si la comprobación previa del documento mostró que no estaban instaladas).
--
-- El historial (supabase_migrations.schema_migrations) NO se toca aquí: se corrige
-- después con `supabase migration repair --status reverted <versiones>`, también con
-- autorización.

begin;
set local lock_timeout = '5s';

do $$
begin
  if exists (select 1 from cercly_ugc_privado.denuncias where tipo = 'oferta')
     or exists (select 1 from cercly_ugc_privado.retirados where tipo = 'oferta') then
    raise exception 'Hay denuncias o retiros de tipo oferta: el titular decide qué hacer con ellos antes de revertir';
  end if;
end $$;

-- 1. Productos y servicios (20261203150000) ----------------------------------
drop function public.guardar_oferta_establecimiento(uuid, text, text, text, boolean, uuid);
drop function public.eliminar_oferta_establecimiento(uuid);
drop function public.ofertas_establecimiento_gestion(uuid);
drop table public.ofertas_establecimiento;
do $$
declare
  v_dependientes text;
begin
  select string_agg(distinct pg_describe_object(d.classid, d.objid, d.objsubid), '; ')
    into v_dependientes
  from pg_catalog.pg_depend d
  cross join lateral pg_catalog.pg_identify_object(d.refclassid, d.refobjid, 0) ref
  cross join lateral pg_catalog.pg_identify_object(d.classid, d.objid, 0) dep
  where ref.schema = 'cercly_ofertas_privado' and d.deptype in ('n', 'a')
    and dep.type <> 'schema'
    -- Valores por defecto, restricciones o disparadores no tienen esquema propio:
    -- su identidad nombra la tabla.
    and case when dep.schema is null
             then position('cercly_ofertas_privado.' in coalesce(dep.identity, '')) = 0
             else dep.schema <> 'cercly_ofertas_privado' end;
  if v_dependientes is not null then
    raise exception 'Objetos externos dependen de cercly_ofertas_privado: %', v_dependientes;
  end if;
end $$;
drop schema cercly_ofertas_privado cascade;

alter table cercly_ugc_privado.denuncias drop constraint denuncias_tipo_check;
alter table cercly_ugc_privado.denuncias add constraint denuncias_tipo_check
  check (tipo = any (array['establecimiento'::text, 'fotografia'::text, 'promocion'::text, 'propietario'::text]));

-- Definiciones vigentes en las 51 migraciones de Producción (pg_get_functiondef
-- de una base local con exactamente esa cadena). create or replace conserva
-- propietario y permisos.
CREATE OR REPLACE FUNCTION cercly_account_private.es_referencia_identidad_plataforma(p_constraint oid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    ('cercly_ugc_privado','revisiones','revisiones_revisor_id_fkey','revisor_id','n')
  ) known(schema_name,table_name,constraint_name,column_name,delete_action)
   on n.nspname=known.schema_name and t.relname=known.table_name and c.conname=known.constraint_name
  where c.oid=p_constraint and c.contype='f' and c.convalidated
   and c.confrelid='auth.users'::regclass and c.confdeltype::text=known.delete_action
   and c.conkey=array[(select a.attnum::smallint from pg_catalog.pg_attribute a
     where a.attrelid=c.conrelid and a.attname=known.column_name and not a.attisdropped)]
   and c.confkey=array[(select a.attnum::smallint from pg_catalog.pg_attribute a
     where a.attrelid=c.confrelid and a.attname='id' and not a.attisdropped)]
 );
$function$
;

CREATE OR REPLACE FUNCTION cercly_ugc_privado.negocio(p_tipo text, p_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when p_tipo in ('establecimiento','propietario') then (select id from public.establecimientos where id=p_id)
 when p_tipo='fotografia' then (select establecimiento_id from public.fotos_establecimiento where id=p_id)
 when p_tipo='promocion' then (select establecimiento_id from public.promociones where id=p_id) end;
$function$
;

CREATE OR REPLACE FUNCTION cercly_ugc_privado.visible_objetivo(p_tipo text, p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce((
   select cercly_ugc_privado.visible_fila(p_tipo,p_id,e.id,e.propietario_id)
   from public.establecimientos e
   where e.id=cercly_ugc_privado.negocio(p_tipo,p_id)
     and (p_tipo<>'promocion' or exists (
       select 1 from public.promociones p
       where p.id=p_id and p.activa and now() between p.fecha_inicio and p.fecha_fin
     ))
 ),false);
$function$
;

CREATE OR REPLACE FUNCTION public.ugc_contexto_denuncia(p_denuncia_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d cercly_ugc_privado.denuncias; e public.establecimientos; contenido jsonb;
begin
 perform cercly_ugc_privado.exigir_sesion();
 if not public.es_administrador() then raise exception using errcode='42501',message='Administrador requerido'; end if;
 select * into d from cercly_ugc_privado.denuncias where id=p_denuncia_id;
 if not found then raise exception using errcode='22023',message='Denuncia inexistente'; end if;
 select * into e from public.establecimientos where id=cercly_ugc_privado.negocio(d.tipo,d.objetivo_id);
 contenido:=jsonb_build_object('establecimiento_id',e.id,'nombre',e.nombre,'descripcion',e.descripcion);
 if d.tipo='fotografia' then contenido:=contenido||coalesce((select jsonb_build_object('ruta',ruta_storage,'bucket','establecimientos-imagenes') from public.fotos_establecimiento where id=d.objetivo_id),'{}');
 elsif d.tipo='promocion' then contenido:=contenido||coalesce((select jsonb_build_object('titulo',titulo,'texto',descripcion,'ruta',imagen_ruta_storage,'bucket','promociones-imagenes') from public.promociones where id=d.objetivo_id),'{}'); end if;
 return contenido||jsonb_build_object('historial',coalesce((select jsonb_agg(jsonb_build_object('anterior',estado_anterior,'nuevo',estado_nuevo,'motivo',motivo,'fecha',creada_en) order by id) from cercly_ugc_privado.revisiones where denuncia_id=d.id),'[]'));
end $function$
;

CREATE OR REPLACE FUNCTION public.ugc_denunciar(p_tipo text, p_objetivo_id uuid, p_motivo text, p_detalle text DEFAULT ''::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=cercly_ugc_privado.exigir_sesion(); b uuid; responsable uuid; r uuid;
begin
 if p_tipo not in ('establecimiento','fotografia','promocion','propietario') or p_tipo is null
 or p_motivo not in ('ofensivo','ilegal','enganoso','discriminatorio','derechos','privacidad','spam','otro') or p_motivo is null
 or p_detalle is null or char_length(p_detalle)>500 then raise exception using errcode='22023',message='Denuncia inválida'; end if;
 b:=cercly_ugc_privado.negocio(p_tipo,p_objetivo_id);
 select propietario_id into responsable from public.establecimientos where id=b and estado='aprobado' and publicable;
 if not found or not cercly_ugc_privado.visible_objetivo(p_tipo,p_objetivo_id) or responsable=u or (p_tipo='propietario' and responsable is null) then raise exception using errcode='42501',message='Contenido no disponible para denunciar'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,20261120));
 select id into r from cercly_ugc_privado.denuncias where denunciante_id=u and tipo=p_tipo and objetivo_id=p_objetivo_id and estado in ('nueva','en_revision');
 if found then return r; end if;
 if (select count(*) from cercly_ugc_privado.denuncias where denunciante_id=u and creada_en>now()-interval '1 hour')>=10
 or (select count(*) from cercly_ugc_privado.denuncias where denunciante_id=u and creada_en>now()-interval '1 day')>=20 then
 raise exception using errcode='P0001',message='Límite de denuncias alcanzado. Inténtalo más tarde.'; end if;
 insert into cercly_ugc_privado.denuncias(denunciante_id,tipo,objetivo_id,responsable_id,motivo,detalle) values(u,p_tipo,p_objetivo_id,responsable,p_motivo,trim(p_detalle)) returning id into r;
 return r;
end $function$
;

-- 2. Buscador v2 (20261203120000) --------------------------------------------
drop function public.buscar_establecimientos_v2(text, double precision, double precision, integer, uuid, uuid[], boolean, integer, integer);
drop function public.sugerencias_busqueda(text, integer);
drop index public.establecimientos_busqueda_fts_idx;
drop index public.establecimientos_busqueda_trgm_idx;
drop index public.establecimientos_publicos_nombre_idx;
drop index public.promociones_busqueda_fts_idx;
do $$
declare
  v_dependientes text;
begin
  select string_agg(distinct pg_describe_object(d.classid, d.objid, d.objsubid), '; ')
    into v_dependientes
  from pg_catalog.pg_depend d
  cross join lateral pg_catalog.pg_identify_object(d.refclassid, d.refobjid, 0) ref
  cross join lateral pg_catalog.pg_identify_object(d.classid, d.objid, 0) dep
  where ref.schema = 'cercly_busqueda' and d.deptype in ('n', 'a')
    and dep.type <> 'schema'
    -- Valores por defecto, restricciones o disparadores no tienen esquema propio:
    -- su identidad nombra la tabla.
    and case when dep.schema is null
             then position('cercly_busqueda.' in coalesce(dep.identity, '')) = 0
             else dep.schema <> 'cercly_busqueda' end;
  if v_dependientes is not null then
    raise exception 'Objetos externos dependen de cercly_busqueda: %', v_dependientes;
  end if;
end $$;
drop schema cercly_busqueda cascade;

-- 3. Calificaciones (20261203090000) -----------------------------------------
-- La redefinición de es_referencia_identidad_plataforma ya se restauró arriba.
drop function public.calificar_establecimiento(uuid, integer);
drop function public.eliminar_mi_calificacion(uuid);
drop function public.mi_calificacion_establecimiento(uuid);
drop function public.estadisticas_calificaciones_establecimiento(uuid);
drop function public.admin_calificaciones_establecimiento(uuid, integer, integer);
drop function public.admin_moderar_calificacion(uuid, text, text);
drop table public.resumen_calificaciones;
do $$
declare
  v_dependientes text;
begin
  select string_agg(distinct pg_describe_object(d.classid, d.objid, d.objsubid), '; ')
    into v_dependientes
  from pg_catalog.pg_depend d
  cross join lateral pg_catalog.pg_identify_object(d.refclassid, d.refobjid, 0) ref
  cross join lateral pg_catalog.pg_identify_object(d.classid, d.objid, 0) dep
  where ref.schema = 'cercly_calificaciones_privado' and d.deptype in ('n', 'a')
    and dep.type <> 'schema'
    -- Valores por defecto, restricciones o disparadores no tienen esquema propio:
    -- su identidad nombra la tabla.
    and case when dep.schema is null
             then position('cercly_calificaciones_privado.' in coalesce(dep.identity, '')) = 0
             else dep.schema <> 'cercly_calificaciones_privado' end;
  if v_dependientes is not null then
    raise exception 'Objetos externos dependen de cercly_calificaciones_privado: %', v_dependientes;
  end if;
end $$;
drop schema cercly_calificaciones_privado cascade;

-- 4. Extensiones, solo si se pidió expresamente ------------------------------
do $$
begin
  if current_setting('cercly.quitar_extensiones', true) = 'si' then
    drop extension if exists pg_trgm;
    drop extension if exists unaccent;
  end if;
end $$;

commit;
