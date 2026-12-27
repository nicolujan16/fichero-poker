-- Usuarios reales (Supabase Auth) y salas. Se agrega al lado del sistema viejo; 04 lo retira.
create table fichero.perfiles(
  id uuid primary key references auth.users(id) on delete cascade,
  usuario text not null unique check(usuario ~ '^[a-z0-9_]{3,14}$'),
  nombre text not null, creado timestamptz not null default now());
create table fichero.salas(
  id text primary key, nombre text not null, dueno text not null references fichero.perfiles(usuario) on delete cascade,
  v bigint not null default 1, doc jsonb, cerrada boolean not null default false,
  creada timestamptz not null default now(), actividad timestamptz not null default now());
create index on fichero.salas(dueno);
create table fichero.miembros(
  sala text not null references fichero.salas(id) on delete cascade,
  usuario text not null references fichero.perfiles(usuario) on delete cascade,
  entro timestamptz not null default clock_timestamp(), primary key(sala,usuario));
create index on fichero.miembros(usuario);
create table fichero.movidas(
  n bigint generated always as identity primary key, sala text not null references fichero.salas(id) on delete cascade,
  hand text not null, quien text not null, a jsonb not null);
create index on fichero.movidas(sala,hand);
alter table fichero.perfiles enable row level security;
alter table fichero.salas enable row level security;
alter table fichero.miembros enable row level security;
alter table fichero.movidas enable row level security;
alter table fichero.partidas add column sala text not null default 'Mesa', add column jugadores text[] not null default '{}';
create index on fichero.partidas using gin(jugadores);

create function fichero.ids(doc jsonb, acts jsonb) returns text[] language sql immutable set search_path='' as $$
  select coalesce(array_agg(distinct x),'{}') from (
    select p->>'id' x from jsonb_array_elements(doc->'base'->'players') p
    union select a->>'pid' from jsonb_array_elements(coalesce(acts,'[]')) a where a->>'t'='add') q where x is not null $$;

create function fichero.yo() returns fichero.perfiles language sql stable set search_path='' as $$
  select p from fichero.perfiles p where p.id=(select auth.uid()) $$;

-- Lo llama solo la función registro, con la clave de servicio.
create function public.perfil_nuevo(id uuid, usuario text, nombre text) returns jsonb language plpgsql security definer set search_path='' as $$
begin
  insert into fichero.perfiles(id,usuario,nombre) values(perfil_nuevo.id,perfil_nuevo.usuario,perfil_nuevo.nombre);
  return jsonb_build_object('ok',true);
exception when unique_violation then return jsonb_build_object('error','existe');
end $$;
create function public.registro_abierto(usuario text) returns text language sql stable security definer set search_path='' as $$
  select case when exists(select 1 from fichero.perfiles p where p.usuario=registro_abierto.usuario) then 'existe'
    when (select count(*) from fichero.perfiles where creado>now()-interval '1 hour')>=40 then 'espera' else 'ok' end $$;

create function public.inicio() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo();
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  return jsonb_build_object('yo',jsonb_build_object('id',u.usuario,'name',u.nombre),'salas',coalesce((
    select jsonb_agg(jsonb_build_object('id',s.id,'nombre',s.nombre,'dueno',d.nombre,'mano',(s.doc->>'n')::int,'mia',s.dueno=u.usuario,
      'gente',(select jsonb_agg(p.nombre order by m.entro) from fichero.miembros m join fichero.perfiles p using(usuario) where m.sala=s.id),
      'adentro',exists(select 1 from fichero.miembros m where m.sala=s.id and m.usuario=u.usuario)) order by s.actividad desc)
    from (select * from fichero.salas z where not z.cerrada and (z.actividad>now()-interval '2 days' or z.dueno=u.usuario) order by z.actividad desc limit 50) s
    join fichero.perfiles d on d.usuario=s.dueno),'[]'));
end $$;

create function public.historial() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo();
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  return jsonb_build_object('yo',u.usuario,'partidas',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'fecha',p.fecha,'sala',p.sala,'doc',p.doc,'acts',p.acts) order by p.id desc)
    from (select * from fichero.partidas x where x.jugadores @> array[u.usuario] order by x.id desc limit 100) p),'[]'));
end $$;

create function public.sala_crear(nombre text) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo(); nom text:=left(trim(sala_crear.nombre),30); s text;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  if coalesce(nom,'')='' then return jsonb_build_object('error','nombre'); end if;
  perform 1 from fichero.perfiles where id=u.id for update;
  if (select count(*) from fichero.salas x where x.dueno=u.usuario and not x.cerrada)>=5 then return jsonb_build_object('error','muchas'); end if;
  s:=encode(extensions.gen_random_bytes(5),'hex');
  insert into fichero.salas(id,nombre,dueno) values(s,nom,u.usuario);
  insert into fichero.miembros(sala,usuario) values(s,u.usuario);
  return jsonb_build_object('id',s);
end $$;

create function public.sala_entrar(sala text) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo(); m fichero.salas;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.salas where id=sala_entrar.sala and not cerrada for update;
  if m.id is null then return jsonb_build_object('error','nosala'); end if;
  if not exists(select 1 from fichero.miembros x where x.sala=m.id and x.usuario=u.usuario) then
    if (select count(*) from fichero.miembros x where x.sala=m.id)>=30 then return jsonb_build_object('error','llena'); end if;
    insert into fichero.miembros(sala,usuario) values(m.id,u.usuario);
    update fichero.salas set v=fichero.salas.v+1,actividad=now() where id=m.id;
  end if;
  return jsonb_build_object('ok',true);
end $$;

create function public.sala_estado(sala text, v bigint) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo(); m fichero.salas;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.salas where id=sala_estado.sala and not cerrada;
  if m.id is null then return jsonb_build_object('error','nosala'); end if;
  if m.v=sala_estado.v then return jsonb_build_object('v',m.v); end if;
  return jsonb_build_object('v',m.v,'mesa',m.doc,'yo',jsonb_build_object('id',u.usuario,'name',u.nombre,'admin',m.dueno=u.usuario),
    'sala',jsonb_build_object('nombre',m.nombre,'dueno',(select p.nombre from fichero.perfiles p where p.usuario=m.dueno)),
    'usuarios',(select jsonb_agg(jsonb_build_object('id',p.usuario,'name',p.nombre) order by x.entro) from fichero.miembros x join fichero.perfiles p using(usuario) where x.sala=m.id),
    'acts',coalesce((select jsonb_agg(j.a||jsonb_build_object('n',j.n,'by',j.quien) order by j.n) from fichero.movidas j where j.sala=m.id and j.hand=m.doc->>'hand'),'[]'));
end $$;

create function public.sala_jugar(sala text, hand text, a jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo(); m fichero.salas; t text:=a->>'t'; c text; adm boolean; ac jsonb;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.salas where id=sala_jugar.sala and not cerrada for update;
  if m.id is null then return jsonb_build_object('error','nosala'); end if;
  if m.doc->>'hand' is distinct from sala_jugar.hand then return jsonb_build_object('error','tarde'); end if;
  adm:=m.dueno=u.usuario;
  if length(a::text)>4000 or t is null or t not in('fold','call','raise','win','buy','set','out','blinds','add') then return jsonb_build_object('error','mal'); end if;
  foreach c in array array['x','k','sb','bb'] loop
    if a ? c and not(c='x' and t='out') and (a->>c is null or a->>c !~ '^[0-9]{1,9}$') then return jsonb_build_object('error','mal'); end if;
  end loop;
  if (t in('raise','buy','set') and not a ? 'x') or (t='blinds' and not(a ? 'sb' and a ? 'bb')) or (t='win' and jsonb_typeof(a->'w') is distinct from 'object') then return jsonb_build_object('error','mal'); end if;
  if t='add' and not exists(select 1 from fichero.miembros x where x.sala=m.id and x.usuario=sala_jugar.a->>'pid') then return jsonb_build_object('error','mal'); end if;
  select coalesce(jsonb_agg(j.a),'[]') into ac from fichero.movidas j where j.sala=m.id and j.hand=sala_jugar.hand;
  if not adm and (not u.usuario=any(fichero.ids(m.doc,ac)) or t in('buy','set','blinds','add') or (t in('fold','call','raise','out') and a->>'p' is distinct from u.usuario)) then return jsonb_build_object('error','permiso'); end if;
  if t in('fold','call','raise','win') and (not a ? 'k' or exists(select 1 from fichero.movidas j where j.sala=m.id and j.hand=sala_jugar.hand and j.a->>'k'=sala_jugar.a->>'k' and j.a->>'t' in('fold','call','raise','win'))) then return jsonb_build_object('error','tarde'); end if;
  if jsonb_array_length(ac)>=2000 then return jsonb_build_object('error','mal'); end if;
  insert into fichero.movidas(sala,hand,quien,a) values(m.id,sala_jugar.hand,u.usuario,
    case when t='add' then sala_jugar.a||jsonb_build_object('name',(select p.nombre from fichero.perfiles p where p.usuario=sala_jugar.a->>'pid')) else sala_jugar.a end);
  update fichero.salas set v=fichero.salas.v+1,actividad=now() where id=m.id;
  return jsonb_build_object('ok',true);
end $$;

create function fichero.archivar(m fichero.salas) returns void language plpgsql set search_path='' as $$
declare ac jsonb;
begin
  if coalesce((m.doc->>'n')::int,0)=0 then return; end if;
  select coalesce(jsonb_agg(j.a||jsonb_build_object('n',j.n,'by',j.quien) order by j.n),'[]') into ac from fichero.movidas j where j.sala=m.id and j.hand=m.doc->>'hand';
  insert into fichero.partidas(doc,acts,sala,jugadores) values(m.doc-'prev',ac,m.nombre,fichero.ids(m.doc,ac));
end $$;

create function public.sala_mano(sala text, v bigint, doc jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo(); m fichero.salas; js text[]; ac jsonb;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.salas where id=sala_mano.sala and not cerrada for update;
  if m.id is null then return jsonb_build_object('error','nosala'); end if;
  if m.v<>sala_mano.v then return jsonb_build_object('error','tarde'); end if;
  if sala_mano.doc is not null then
    if length(doc::text)>60000 or jsonb_typeof(doc->'base'->'players') is distinct from 'array' or coalesce(doc->>'n','') !~ '^[0-9]{1,6}$' or coalesce(doc->>'hand','')='' then return jsonb_build_object('error','mal'); end if;
    js:=fichero.ids(doc,null);
    if cardinality(js) not between 2 and 10 or cardinality(js)<>jsonb_array_length(doc->'base'->'players')
      or exists(select 1 from unnest(js) x where not exists(select 1 from fichero.miembros b where b.sala=m.id and b.usuario=x))
      or exists(select 1 from jsonb_array_elements(doc->'base'->'players') p where coalesce(p->>'stack','') !~ '^[0-9]{1,10}$' or coalesce(p->>'buy','') !~ '^[0-9]{1,10}$') then return jsonb_build_object('error','mal'); end if;
  end if;
  if m.dueno<>u.usuario then
    select coalesce(jsonb_agg(j.a),'[]') into ac from fichero.movidas j where j.sala=m.id and j.hand=m.doc->>'hand';
    if m.doc is null or doc is null or (doc->>'n')::int is distinct from (m.doc->>'n')::int+1 or not u.usuario=any(fichero.ids(m.doc,ac)) then return jsonb_build_object('error','permiso'); end if;
  end if;
  if sala_mano.doc is null or (sala_mano.doc->>'n')::int=0 then perform fichero.archivar(m); end if;
  update fichero.salas set v=fichero.salas.v+1, doc=sala_mano.doc, actividad=now() where id=m.id;
  delete from fichero.movidas j where j.sala=m.id and j.hand is distinct from sala_mano.doc->>'hand' and j.hand is distinct from sala_mano.doc->'prev'->>'hand';
  return jsonb_build_object('ok',true);
end $$;

create function public.sala_deshacer(sala text, v bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo(); m fichero.salas; j fichero.movidas;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.salas where id=sala_deshacer.sala and not cerrada for update;
  if m.id is null then return jsonb_build_object('error','nosala'); end if;
  if m.v<>sala_deshacer.v then return jsonb_build_object('error','tarde'); end if;
  select * into j from fichero.movidas x where x.sala=m.id and x.hand=m.doc->>'hand' order by x.n desc limit 1;
  if j.n is not null then
    if m.dueno<>u.usuario and j.quien<>u.usuario then return jsonb_build_object('error','permiso'); end if;
    delete from fichero.movidas x where x.n=j.n;
  elsif m.dueno=u.usuario and m.doc ? 'prev' then update fichero.salas set doc=m.doc->'prev' where id=m.id;
  else return jsonb_build_object('error','permiso'); end if;
  update fichero.salas set v=fichero.salas.v+1,actividad=now() where id=m.id;
  return jsonb_build_object('ok',true);
end $$;

create function public.sala_cerrar(sala text) returns jsonb language plpgsql security definer set search_path='' as $$
declare u fichero.perfiles:=fichero.yo(); m fichero.salas;
begin
  if u.id is null then return jsonb_build_object('error','sesion'); end if;
  select * into m from fichero.salas where id=sala_cerrar.sala and not cerrada for update;
  if m.id is null then return jsonb_build_object('error','nosala'); end if;
  if m.dueno<>u.usuario then return jsonb_build_object('error','permiso'); end if;
  perform fichero.archivar(m);
  delete from fichero.movidas x where x.sala=m.id;
  update fichero.salas set cerrada=true,doc=null,v=fichero.salas.v+1 where id=m.id;
  return jsonb_build_object('ok',true);
end $$;

revoke all on all functions in schema fichero from public;
do $$ declare f text; begin
  foreach f in array array['inicio()','historial()','sala_crear(text)','sala_entrar(text)','sala_estado(text,bigint)','sala_jugar(text,text,jsonb)','sala_mano(text,bigint,jsonb)','sala_deshacer(text,bigint)','sala_cerrar(text)'] loop
    execute 'revoke all on function public.'||f||' from public, anon'; execute 'grant execute on function public.'||f||' to authenticated';
  end loop;
  foreach f in array array['perfil_nuevo(uuid,text,text)','registro_abierto(text)'] loop
    execute 'revoke all on function public.'||f||' from public, anon, authenticated'; execute 'grant execute on function public.'||f||' to service_role';
  end loop;
end $$;
