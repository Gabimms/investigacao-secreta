create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;

create table if not exists private.admin_config (
  id boolean primary key default true check (id),
  password_hash text not null
);

create table if not exists private.players (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  code text not null unique,
  clue text not null default '',
  objective text not null default '',
  role text not null default 'INOCENTE'
    check (role in ('INOCENTE', 'ASSASSINO'))
);

create table if not exists private.votes (
  player_code text primary key references private.players(code) on delete cascade,
  suspect_code text not null references private.players(code) on delete cascade
);

alter table private.admin_config enable row level security;
alter table private.players enable row level security;
alter table private.votes enable row level security;

revoke all on schema private from public, anon, authenticated;
revoke all on all tables in schema private from public, anon, authenticated;

insert into private.admin_config (id, password_hash)
values (true, extensions.crypt('TROQUE-ESTA-SENHA', extensions.gen_salt('bf')))
on conflict (id) do nothing;

create or replace function private.admin_password_is_valid(p_password text)
returns boolean
language sql
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from private.admin_config
    where id
      and password_hash = extensions.crypt(p_password, password_hash)
  );
$$;

create or replace function public.admin_authenticate(p_password text)
returns boolean
language sql
security definer
set search_path = ''
as $$
  select private.admin_password_is_valid(p_password);
$$;

create or replace function public.admin_get_data(p_password text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.admin_password_is_valid(p_password) then
    raise exception 'Senha administrativa incorreta';
  end if;

  return jsonb_build_object(
    'players', coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', p.name,
        'code', p.code,
        'clue', p.clue,
        'objective', p.objective,
        'role', p.role
      ) order by p.name)
      from private.players p
    ), '[]'::jsonb),
    'votes', coalesce((
      select jsonb_object_agg(v.player_code, p.name)
      from private.votes v
      join private.players p on p.code = v.suspect_code
    ), '{}'::jsonb)
  );
end;
$$;

create or replace function public.admin_add_player(
  p_password text, p_name text, p_code text, p_clue text, p_objective text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.admin_password_is_valid(p_password) then
    raise exception 'Senha administrativa incorreta';
  end if;
  if nullif(trim(p_name), '') is null then
    raise exception 'Informe o nome do participante';
  end if;
  if p_code !~ '^[A-HJ-NP-Z2-9]{12}$' then
    raise exception 'Código de participante inválido';
  end if;

  insert into private.players (name, code, clue, objective)
  values (trim(p_name), p_code, coalesce(p_clue, ''), coalesce(p_objective, ''));
end;
$$;

create or replace function public.admin_update_player_text(
  p_password text, p_code text, p_field text, p_value text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.admin_password_is_valid(p_password) then
    raise exception 'Senha administrativa incorreta';
  end if;
  if p_field = 'clue' then
    update private.players set clue = coalesce(p_value, '') where code = p_code;
  elsif p_field = 'objective' then
    update private.players set objective = coalesce(p_value, '') where code = p_code;
  else
    raise exception 'Campo inválido';
  end if;
  if not found then
    raise exception 'Participante não encontrado';
  end if;
end;
$$;

create or replace function public.admin_remove_player(p_password text, p_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.admin_password_is_valid(p_password) then
    raise exception 'Senha administrativa incorreta';
  end if;
  delete from private.players where code = p_code;
  if not found then
    raise exception 'Participante não encontrado';
  end if;
end;
$$;

create or replace function public.admin_set_assassin(p_password text, p_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.admin_password_is_valid(p_password) then
    raise exception 'Senha administrativa incorreta';
  end if;
  if not exists (select 1 from private.players where code = p_code) then
    raise exception 'Participante não encontrado';
  end if;
  update private.players
  set role = 'INOCENTE'
  where role = 'ASSASSINO' and code <> p_code;

  update private.players
  set role = 'ASSASSINO'
  where code = p_code;
  if not found then
    raise exception 'Não foi possível designar o assassino';
  end if;
end;
$$;

create or replace function public.player_get_dossier(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  dossier jsonb;
begin
  select jsonb_build_object(
    'name', p.name,
    'code', p.code,
    'clue', p.clue,
    'objective', p.objective,
    'role', p.role,
    'suspects', coalesce((
      select jsonb_agg(jsonb_build_object('name', s.name, 'code', s.code) order by s.name, s.code)
      from private.players s
    ), '[]'::jsonb)
  )
  into dossier
  from private.players p
  where p.code = upper(trim(p_code));

  if dossier is null then
    raise exception 'Código de participante inválido';
  end if;
  return dossier;
end;
$$;

create or replace function public.player_submit_vote(p_code text, p_suspect_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from private.players where code = upper(trim(p_code))) then
    raise exception 'Código de participante inválido';
  end if;
  if not exists (select 1 from private.players where code = p_suspect_code) then
    raise exception 'Suspeito inválido';
  end if;

  insert into private.votes (player_code, suspect_code)
  values (upper(trim(p_code)), p_suspect_code)
  on conflict (player_code) do update set suspect_code = excluded.suspect_code;
end;
$$;

create or replace function public.admin_reveal_result(p_password text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  assassin_name text;
  top_suspect text;
  player_list jsonb;
begin
  if not private.admin_password_is_valid(p_password) then
    raise exception 'Senha administrativa incorreta';
  end if;

  select name into assassin_name from private.players where role = 'ASSASSINO' limit 1;
  select p.name into top_suspect
  from private.votes v
  join private.players p on p.code = v.suspect_code
  group by p.code, p.name
  order by count(*) desc, p.name, p.code
  limit 1;
  select coalesce(jsonb_agg(jsonb_build_object('name', name, 'role', role) order by name), '[]'::jsonb)
  into player_list
  from private.players;

  return jsonb_build_object(
    'assassin', assassin_name,
    'mostVoted', top_suspect,
    'innocentsWon', assassin_name is not null and top_suspect = assassin_name,
    'players', player_list
  );
end;
$$;

revoke all on function private.admin_password_is_valid(text) from public, anon, authenticated;
revoke all on function public.admin_authenticate(text) from public, anon, authenticated;
revoke all on function public.admin_get_data(text) from public, anon, authenticated;
revoke all on function public.admin_add_player(text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.admin_update_player_text(text, text, text, text) from public, anon, authenticated;
revoke all on function public.admin_remove_player(text, text) from public, anon, authenticated;
revoke all on function public.admin_set_assassin(text, text) from public, anon, authenticated;
revoke all on function public.player_get_dossier(text) from public, anon, authenticated;
revoke all on function public.player_submit_vote(text, text) from public, anon, authenticated;
revoke all on function public.admin_reveal_result(text) from public, anon, authenticated;

grant execute on function public.admin_authenticate(text) to anon, authenticated;
grant execute on function public.admin_get_data(text) to anon, authenticated;
grant execute on function public.admin_add_player(text, text, text, text, text) to anon, authenticated;
grant execute on function public.admin_update_player_text(text, text, text, text) to anon, authenticated;
grant execute on function public.admin_remove_player(text, text) to anon, authenticated;
grant execute on function public.admin_set_assassin(text, text) to anon, authenticated;
grant execute on function public.player_get_dossier(text) to anon, authenticated;
grant execute on function public.player_submit_vote(text, text) to anon, authenticated;
grant execute on function public.admin_reveal_result(text) to anon, authenticated;
