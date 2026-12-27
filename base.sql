-- Fichero de póker: todo vive en un esquema privado; la página solo puede llamar a estas funciones.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema fichero;
revoke all on schema fichero from public;
create table fichero.usuarios(id text primary key, nombre text not null, admin boolean not null default false, hash text not null, fallos int not null default 0, bloqueado timestamptz);
create table fichero.sesiones(token text primary key, usuario text not null references fichero.usuarios on delete cascade, vence timestamptz not null);
create index on fichero.sesiones(usuario);
create table fichero.mesa(id int primary key check(id=1), v bigint not null, doc jsonb);
insert into fichero.mesa values(1,1,null);
create table fichero.jugadas(n bigint generated always as identity primary key, hand text not null, quien text not null, a jsonb not null);
create index on fichero.jugadas(hand);
alter table fichero.usuarios enable row level security;
alter table fichero.sesiones enable row level security;
alter table fichero.mesa enable row level security;
alter table fichero.jugadas enable row level security;

create function fichero.quien(t text) returns fichero.usuarios language sql stable set search_path='' as $$
  select u from fichero.sesiones s join fichero.usuarios u on u.id=s.usuario
  where s.token=encode(extensions.digest(t,'sha256'),'hex') and s.vence>now() $$;

create function public.entrar(usuario text, clave text) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.usuarios; t text;
begin
  select * into u from fichero.usuarios where id=lower(trim(entrar.usuario)) for update;
  if u.id is null then return jsonb_build_object('error','clave'); end if;
  if u.bloqueado>now() then return jsonb_build_object('error','espera'); end if;
  if left(clave,72) is null or extensions.crypt(left(clave,72),u.hash)<>u.hash then
    update fichero.usuarios set fallos=case when fallos>=9 then 0 else fallos+1 end,
      bloqueado=case when fallos>=9 then now()+interval '3 minutes' end where id=u.id;
    return jsonb_build_object('error','clave');
  end if;
  update fichero.usuarios set fallos=0,bloqueado=null where id=u.id;
  delete from fichero.sesiones where vence<now();
  t:=encode(extensions.gen_random_bytes(24),'hex');
  insert into fichero.sesiones values(encode(extensions.digest(t,'sha256'),'hex'),u.id,now()+interval '60 days');
  return jsonb_build_object('token',t);
end $$;

create function public.salir(token text) returns void language sql security definer set search_path='' as $$
  delete from fichero.sesiones s where s.token=encode(extensions.digest(salir.token,'sha256'),'hex') $$;

create function public.cambiar_clave(token text, vieja text, nueva text) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.usuarios:=fichero.quien(token);
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  if nueva is null or length(nueva) not between 6 and 72 then return jsonb_build_object('error','corta'); end if;
  if vieja is null or extensions.crypt(left(vieja,72),u.hash)<>u.hash then return jsonb_build_object('error','clave'); end if;
  update fichero.usuarios set hash=extensions.crypt(nueva,extensions.gen_salt('bf',8)) where id=u.id;
  delete from fichero.sesiones s where s.usuario=u.id and s.token<>encode(extensions.digest(cambiar_clave.token,'sha256'),'hex');
  return jsonb_build_object('ok',true);
end $$;

create function public.estado(token text, v bigint) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u fichero.usuarios:=fichero.quien(token); m fichero.mesa;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.mesa where id=1;
  if m.v=estado.v then return jsonb_build_object('v',m.v); end if;
  return jsonb_build_object('v',m.v,'mesa',m.doc,'yo',jsonb_build_object('id',u.id,'admin',u.admin),
    'usuarios',(select jsonb_agg(jsonb_build_object('id',x.id,'name',x.nombre) order by x.nombre) from fichero.usuarios x),
    'acts',coalesce((select jsonb_agg(j.a||jsonb_build_object('n',j.n,'by',j.quien) order by j.n) from fichero.jugadas j where j.hand=m.doc->>'hand'),'[]'));
end $$;

create function public.jugar(token text, hand text, a jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.usuarios:=fichero.quien(token); m fichero.mesa; t text:=a->>'t'; c text;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.mesa where id=1 for update;
  if m.doc->>'hand' is distinct from jugar.hand then return jsonb_build_object('error','tarde'); end if;
  if length(a::text)>4000 or t is null or t not in('fold','call','raise','win','buy','set','out','blinds','add') then return jsonb_build_object('error','mal'); end if;
  foreach c in array array['x','k','sb','bb'] loop
    if a ? c and not(c='x' and t='out') and (a->>c is null or a->>c !~ '^[0-9]{1,9}$') then return jsonb_build_object('error','mal'); end if;
  end loop;
  if t in('raise','buy','set') and not a ? 'x' then return jsonb_build_object('error','mal'); end if;
  if not u.admin and (t in('buy','set','blinds','add') or (t in('fold','call','raise','out') and a->>'p' is distinct from u.id)) then return jsonb_build_object('error','permiso'); end if;
  if t in('fold','call','raise','win') and (not a ? 'k' or exists(select 1 from fichero.jugadas j where j.hand=jugar.hand and j.a->>'k'=jugar.a->>'k' and j.a->>'t' in('fold','call','raise','win'))) then return jsonb_build_object('error','tarde'); end if;
  insert into fichero.jugadas(hand,quien,a) values(jugar.hand,u.id,jugar.a);
  update fichero.mesa set v=fichero.mesa.v+1 where id=1;
  return jsonb_build_object('ok',true);
end $$;

create function public.mano(token text, v bigint, doc jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.usuarios:=fichero.quien(token); m fichero.mesa;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.mesa where id=1 for update;
  if m.v<>mano.v then return jsonb_build_object('error','tarde'); end if;
  if length(doc::text)>60000 then return jsonb_build_object('error','mal'); end if;
  if not u.admin and (m.doc is null or doc is null or (doc->>'n')::int is distinct from (m.doc->>'n')::int+1) then return jsonb_build_object('error','permiso'); end if;
  update fichero.mesa set v=fichero.mesa.v+1, doc=mano.doc where id=1;
  delete from fichero.jugadas j where j.hand is distinct from mano.doc->>'hand' and j.hand is distinct from mano.doc->'prev'->>'hand';
  return jsonb_build_object('ok',true);
end $$;

create function public.deshacer(token text, v bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.usuarios:=fichero.quien(token); m fichero.mesa; j fichero.jugadas;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.mesa where id=1 for update;
  if m.v<>deshacer.v then return jsonb_build_object('error','tarde'); end if;
  select * into j from fichero.jugadas x where x.hand=m.doc->>'hand' order by x.n desc limit 1;
  if j.n is not null then
    if not u.admin and j.quien<>u.id then return jsonb_build_object('error','permiso'); end if;
    delete from fichero.jugadas x where x.n=j.n;
  elsif u.admin and m.doc ? 'prev' then update fichero.mesa set doc=m.doc->'prev' where id=1;
  else return jsonb_build_object('error','permiso'); end if;
  update fichero.mesa set v=fichero.mesa.v+1 where id=1;
  return jsonb_build_object('ok',true);
end $$;

revoke all on all functions in schema fichero from public;
revoke all on function public.entrar(text,text), public.salir(text), public.cambiar_clave(text,text,text), public.estado(text,bigint), public.jugar(text,text,jsonb), public.mano(text,bigint,jsonb), public.deshacer(text,bigint) from public;
grant execute on function public.entrar(text,text), public.salir(text), public.cambiar_clave(text,text,text), public.estado(text,bigint), public.jugar(text,text,jsonb), public.mano(text,bigint,jsonb), public.deshacer(text,bigint) to anon;
