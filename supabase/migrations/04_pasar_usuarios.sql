-- Pasa los usuarios viejos a Supabase Auth con su misma contraseña (bcrypt) y archiva la partida que quedó en la mesa.
insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,
  confirmation_token,recovery_token,email_change_token_new,email_change)
select '00000000-0000-0000-0000-000000000000',gen_random_uuid(),'authenticated','authenticated',id||'@fichero.invalid',hash,now(),
  '{"provider":"email","providers":["email"]}','{}',now(),now(),'','','',''
from fichero.usuarios;
insert into auth.identities(provider_id,user_id,identity_data,provider,created_at,updated_at)
select u.id::text,u.id,jsonb_build_object('sub',u.id::text,'email',u.email,'email_verified',true,'phone_verified',false),'email',now(),now()
from auth.users u join fichero.usuarios v on u.email=v.id||'@fichero.invalid';
insert into fichero.perfiles(id,usuario,nombre)
select u.id,v.id,v.nombre from auth.users u join fichero.usuarios v on u.email=v.id||'@fichero.invalid';

update fichero.partidas set jugadores=fichero.ids(doc,acts);
with m as (select doc, coalesce((select jsonb_agg(j.a||jsonb_build_object('n',j.n,'by',j.quien) order by j.n) from fichero.jugadas j where j.hand=mesa.doc->>'hand'),'[]') acts from fichero.mesa where (doc->>'n')::int>0)
insert into fichero.partidas(doc,acts,sala,jugadores) select doc-'prev',acts,'Primera noche',fichero.ids(doc,acts) from m;
update fichero.mesa set doc=null,v=v+1;
delete from fichero.jugadas;
