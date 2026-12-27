-- Partidas guardadas: al terminar una partida (o repartir una nueva encima) se archiva antes de borrarla.
create table fichero.partidas(id bigint generated always as identity primary key, fecha timestamptz not null default now(), doc jsonb not null, acts jsonb not null);
alter table fichero.partidas enable row level security;

create or replace function public.mano(token text, v bigint, doc jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.usuarios:=fichero.quien(token); m fichero.mesa;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.mesa where id=1 for update;
  if m.v<>mano.v then return jsonb_build_object('error','tarde'); end if;
  if length(doc::text)>60000 then return jsonb_build_object('error','mal'); end if;
  if not u.admin and (m.doc is null or doc is null or (doc->>'n')::int is distinct from (m.doc->>'n')::int+1) then return jsonb_build_object('error','permiso'); end if;
  if (m.doc->>'n')::int>0 and (mano.doc is null or (mano.doc->>'n')::int=0) then
    insert into fichero.partidas(doc,acts) values(m.doc-'prev',
      coalesce((select jsonb_agg(j.a||jsonb_build_object('n',j.n,'by',j.quien) order by j.n) from fichero.jugadas j where j.hand=m.doc->>'hand'),'[]'));
  end if;
  update fichero.mesa set v=fichero.mesa.v+1, doc=mano.doc where id=1;
  delete from fichero.jugadas j where j.hand is distinct from mano.doc->>'hand' and j.hand is distinct from mano.doc->'prev'->>'hand';
  return jsonb_build_object('ok',true);
end $$;

create function public.partidas(token text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u fichero.usuarios:=fichero.quien(token);
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  return jsonb_build_object('partidas',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'fecha',p.fecha,'doc',p.doc,'acts',p.acts) order by p.id desc) from (select * from fichero.partidas order by id desc limit 50) p),'[]'));
end $$;
revoke all on function public.partidas(text) from public;
grant execute on function public.partidas(text) to anon;
