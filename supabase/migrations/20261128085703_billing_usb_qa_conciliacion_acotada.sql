begin;
set local lock_timeout = '5s';

-- Vacío fuera del laboratorio. El LOGIN USB solo ejecuta esta puerta.
create table cercly_comercial_privado.play_usb_piloto (
  unico boolean primary key default true check (unico),
  tester uuid not null references auth.users(id) on delete cascade
);
create table cercly_comercial_privado.play_usb_compras (
  huella text primary key check (huella ~ '^[a-f0-9]{64}$'),
  intencion_id uuid not null references cercly_comercial_privado.play_intenciones(intencion_id)
);
alter table cercly_comercial_privado.play_usb_piloto enable row level security;
alter table cercly_comercial_privado.play_usb_compras enable row level security;
revoke all on cercly_comercial_privado.play_usb_piloto,
  cercly_comercial_privado.play_usb_compras from public,anon,authenticated,service_role;

create role cercly_play_usb_worker nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema cercly_comercial_privado to cercly_play_usb_worker;

create function cercly_comercial_privado.play_usb_puerta(p_operacion text, p_args jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  piloto uuid;
  vinculo uuid;
  recibo uuid;
  digest text;
  respuesta jsonb;
begin
  select tester into piloto from cercly_comercial_privado.play_usb_piloto;
  if piloto is null or jsonb_typeof(p_args) is distinct from 'array' then
    raise exception 'Laboratorio USB no configurado' using errcode = '42501';
  end if;
  case p_operacion
    when 'verificar' then
      return to_jsonb(piloto = (p_args->>0)::uuid);
    when 'play_recibir_cliente' then
      digest := p_args->>3;
      select i.id into vinculo
      from cercly_comercial_privado.intenciones i
      join cercly_comercial_privado.play_intenciones e on e.intencion_id = i.id
      join cercly_comercial_privado.play_productos p on
        (p.codigo_plan,p.version_plan,p.producto) = (i.codigo_plan,i.version_plan,e.producto)
      where i.id = (p_args->>0)::uuid and i.comprador_id = piloto
        and piloto = (p_args->>1)::uuid and e.cuenta = (p_args->>5)::uuid
        and e.contexto = (p_args->>6)::uuid and e.producto = p_args->>7
        and cercly_comercial_privado.autorizado(piloto,i.establecimiento_id);
      if not found then return jsonb_build_object('estado','sin_autorizacion'); end if;
      respuesta := cercly_comercial_privado.play_recibir_cliente(
        vinculo,piloto,(p_args->>2)::uuid,digest,p_args->>4);
      if respuesta->>'solicitud_id' is not null then
        insert into cercly_comercial_privado.play_usb_compras(huella,intencion_id)
          values (digest,vinculo) on conflict do nothing;
        if not exists (select 1 from cercly_comercial_privado.play_usb_compras
                       where huella = digest and intencion_id = vinculo) then
          raise exception 'Recibo USB asociado a otra intención' using errcode = '42501';
        end if;
      end if;
      return respuesta;

    when 'play_registrar_anulacion' then
      digest := p_args->>0;
      select i.id into vinculo from cercly_comercial_privado.play_usb_compras c
      join cercly_comercial_privado.intenciones i on i.id = c.intencion_id
      where c.huella = digest and i.comprador_id = piloto;
      if not found then return to_jsonb('ignorada_fuera_del_piloto'::text); end if;
      perform cercly_comercial_privado.play_bloquear_huella(digest);
      select r.intencion_id into recibo from cercly_comercial_privado.play_recibos r
        where r.huella = digest;
      if not found then
        -- La intención ya fue vinculada a un recibo TEST antes de encolar.
        -- Si el reembolso gana la carrera, debe impedir una adjudicación posterior.
        insert into cercly_comercial_privado.play_recibos(huella,intencion_id,estado)
          values (digest,vinculo,'reembolsada');
        return to_jsonb('reembolsada_antes_de_adjudicar'::text);
      end if;
      if recibo is distinct from vinculo then
        return to_jsonb('ignorada_fuera_del_piloto'::text);
      end if;
      return to_jsonb(cercly_comercial_privado.play_registrar_anulacion(digest));

    when 'play_reclamar' then
      with candidato as (
        select t.id from cercly_comercial_privado.play_trabajos t
        join cercly_comercial_privado.play_usb_compras c using (huella,intencion_id)
        join cercly_comercial_privado.intenciones i on i.id = t.intencion_id
        where i.comprador_id = piloto and t.tipo in ('cliente','consumo')
          and t.estado = 'en_cola' and t.siguiente_en <= clock_timestamp()
          and (t.lease is null or t.lease_hasta <= clock_timestamp())
          and cercly_comercial_privado.autorizado(piloto,i.establecimiento_id)
        order by t.siguiente_en,t.id limit 1 for update of t skip locked
      ), reclamado as (
        update cercly_comercial_privado.play_trabajos t
        set lease = gen_random_uuid(), lease_hasta = clock_timestamp() + interval '1 minute'
        from candidato c where t.id = c.id
        returning t.id,t.tipo,t.huella,t.sobre,t.lease,t.esperar_anulacion,t.intencion_id
      )
      select to_jsonb(r) into respuesta from reclamado r;
      return respuesta;
    else
      if p_operacion not in ('play_cerrar_trabajo','play_aplicar_observacion','play_confirmar_consumo')
        or not exists (
          select 1 from cercly_comercial_privado.play_trabajos t
          join cercly_comercial_privado.play_usb_compras c using (huella,intencion_id)
          join cercly_comercial_privado.intenciones i on i.id = t.intencion_id
          where t.id = (p_args->>0)::uuid and t.lease = (p_args->>1)::uuid
            and t.tipo in ('cliente','consumo') and i.comprador_id = piloto
            and cercly_comercial_privado.autorizado(piloto,i.establecimiento_id)
        ) then
        raise exception 'Operación USB no autorizada' using errcode = '42501';
      end if;
      return cercly_comercial_privado.play_puerta_invocar(p_operacion,p_args);
  end case;
end $$;

revoke all on function cercly_comercial_privado.play_usb_puerta(text,jsonb)
  from public,anon,authenticated,service_role,cercly_play_worker;
grant execute on function cercly_comercial_privado.play_usb_puerta(text,jsonb)
  to cercly_play_usb_worker;
commit;
