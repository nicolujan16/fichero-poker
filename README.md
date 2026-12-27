# Fichero de póker

Fichas, ciegas, turnos y pozos para jugar Texas Hold'em con cartas reales. Cada uno entra con su usuario, crea una sala o se suma a una, y queda el historial de sus partidas.

- `index.html`: la página (GitHub Pages).
- `supabase.js`: supabase-js 2.119.2, sin modificar.
- `supabase/migrations`: la base de datos, en orden.
- `supabase/functions/registro`: alta de usuarios (se publica con `verify_jwt = false`).
