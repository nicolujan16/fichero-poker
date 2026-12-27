-- Se va el login casero y la mesa única: los reemplazan Supabase Auth y las salas.
drop function public.entrar(text,text), public.salir(text), public.cambiar_clave(text,text,text), public.estado(text,bigint),
  public.jugar(text,text,jsonb), public.mano(text,bigint,jsonb), public.deshacer(text,bigint), public.partidas(text), fichero.quien(text);
drop table fichero.sesiones, fichero.usuarios, fichero.jugadas, fichero.mesa;
