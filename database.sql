-- Live-draftens database (Supabase-projektet "Claude", skema managerdraft).
-- Samlet udgave af de migrationer, hvis navne begynder med managerdraft_.
-- Tabellerne er lukkede. Siden kan kun kalde de seks funktioner, og hver kræver en personlig kode.
create schema managerdraft;
revoke all on schema managerdraft from public, anon, authenticated;

create table managerdraft.draft (
  id int primary key generated always as identity,
  kode text not null unique default encode(extensions.gen_random_bytes(16),'hex'),
  startet boolean not null default false,
  version bigint not null default 1,
  oprettet timestamptz not null default now()
);
create table managerdraft.manager (
  id int primary key generated always as identity,
  draft_id int not null references managerdraft.draft on delete cascade,
  plads int not null,
  navn text not null check (length(navn) between 1 and 24),
  mail text check (length(mail) <= 254),  -- kun synlig for arrangøren
  kode text not null unique default encode(extensions.gen_random_bytes(16),'hex')
);
create index on managerdraft.manager (draft_id, plads);
create unique index manager_mail_unik on managerdraft.manager (draft_id, lower(mail));
create table managerdraft.mulig (
  draft_id int not null references managerdraft.draft on delete cascade,
  id text not null check (id ~ '^(s|g:k)[0-9]{1,12}$'),
  primary key (draft_id, id)
);
create table managerdraft.valg (
  draft_id int not null references managerdraft.draft on delete cascade,
  nr int not null,
  manager_id int not null references managerdraft.manager,
  id text not null,
  tid timestamptz not null default now(),
  primary key (draft_id, nr)
);
create index on managerdraft.valg (manager_id);
-- Samme spiller eller GK-hold kan aldrig stå to gange, heller ikke ved samtidige valg
create unique index valg_unik on managerdraft.valg (draft_id, id);
alter table managerdraft.draft enable row level security;
alter table managerdraft.manager enable row level security;
alter table managerdraft.mulig enable row level security;
alter table managerdraft.valg enable row level security;

create function managerdraft.hvem(p_kode text, out draft_id int, out manager_id int, out arrangoer boolean)
language sql stable set search_path = '' as $$
  select d.id, null::int, true from managerdraft.draft d where d.kode = p_kode
  union all
  select m.draft_id, m.id, false from managerdraft.manager m where m.kode = p_kode
  limit 1
$$;

create function public.managerdraft_hent(p_kode text, p_version bigint default 0) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare h record; d managerdraft.draft;
begin
  select * into h from managerdraft.hvem(p_kode);
  if h.draft_id is null then return jsonb_build_object('fejl', 'Linket er ikke gyldigt'); end if;
  select * into d from managerdraft.draft where id = h.draft_id;
  if d.version = p_version then return jsonb_build_object('version', d.version); end if;
  return jsonb_build_object('version', d.version, 'startet', d.startet, 'arrangoer', h.arrangoer,
    'mig', (select count(*) from managerdraft.manager a join managerdraft.manager b on b.id = h.manager_id
            where a.draft_id = d.id and a.plads < b.plads) - case when h.manager_id is null then 1 else 0 end,
    'managere', (select jsonb_agg(case when h.arrangoer then jsonb_build_object('navn', navn, 'id', id, 'kode', kode, 'mail', mail)
                 else jsonb_build_object('navn', navn) end order by plads) from managerdraft.manager where draft_id = d.id),
    'valg', (select coalesce(jsonb_agg(jsonb_build_object('id', id) order by nr), '[]') from managerdraft.valg where draft_id = d.id));
end $$;

create function public.managerdraft_vaelg(p_kode text, p_nr int, p_id text) returns text
language plpgsql security definer set search_path = '' as $$
declare h record; d managerdraft.draft; n int; nr0 int; pl int; tur int; er_gk boolean; antal int; gk int;
begin
  select * into h from managerdraft.hvem(p_kode);
  if h.draft_id is null then return 'Linket er ikke gyldigt'; end if;
  select * into d from managerdraft.draft where id = h.draft_id for update;
  if not d.startet then return 'Draften er ikke startet'; end if;
  select count(*) into n from managerdraft.manager where draft_id = d.id;
  select count(*) into nr0 from managerdraft.valg where draft_id = d.id;
  if nr0 >= n * 19 then return 'Draften er slut'; end if;
  if p_nr is distinct from nr0 then return 'Der er kommet et nyt valg, prøv igen'; end if;
  if p_id like 'm:%' then return 'Der vælges ikke længere en manager. Genindlæs siden.'; end if;
  pl := nr0 % n;
  if (nr0 / n) % 2 = 1 then pl := n - 1 - pl; end if;
  select id into tur from managerdraft.manager where draft_id = d.id order by plads offset pl limit 1;
  if not h.arrangoer and h.manager_id <> tur then return 'Det er ikke din tur'; end if;
  if not exists (select 1 from managerdraft.mulig where draft_id = d.id and id = p_id) then return 'Ukendt valg'; end if;
  er_gk := p_id like 'g:%';
  if exists (select 1 from managerdraft.valg where draft_id = d.id and id = p_id) then
    return case when er_gk then 'Målmanden er taget' else 'Spilleren er taget' end; end if;
  select count(*), count(*) filter (where id like 'g:%') into antal, gk from managerdraft.valg where manager_id = tur;
  if antal = 18 and er_gk then return 'Tribunepladsen er til en spiller';
  elsif antal = 17 and gk = 0 and not er_gk then return 'Du mangler en målmand, og den skal være blandt de første 18';
  end if;
  insert into managerdraft.valg (draft_id, nr, manager_id, id) values (d.id, nr0, tur, p_id);
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

create function public.managerdraft_fortryd(p_kode text, p_nr int) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; c int;
begin
  select * into d from managerdraft.draft where kode = p_kode for update;
  if d.id is null then return 'Kun arrangøren kan fortryde'; end if;
  select count(*) into c from managerdraft.valg where draft_id = d.id;
  if c = 0 or p_nr is distinct from c then return 'Der er kommet et nyt valg, prøv igen'; end if;
  delete from managerdraft.valg where draft_id = d.id and nr = c - 1;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

-- p_managere: [{"id":1,"navn":"Lars","mail":"lars@eksempel.dk"},{"navn":"Ny","mail":"ny@eksempel.dk"}] i rækkefølge.
-- Linket hører til mailadressen: skiftes en adresse ud med en anden, får manageren et nyt link, og det gamle holder op med at virke.
create function public.managerdraft_opsaet(p_kode text, p_managere jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; x jsonb; i int := 0; ny text; gl text;
begin
  select * into d from managerdraft.draft where kode = p_kode for update;
  if d.id is null then return 'Kun arrangøren kan ændre opsætningen'; end if;
  if d.startet then return 'Draften er startet'; end if;
  if jsonb_typeof(p_managere) is distinct from 'array' or jsonb_array_length(p_managere) not between 1 and 20 then
    return 'Der skal være mellem 1 og 20 managere'; end if;
  if exists (select 1 from jsonb_array_elements(p_managere) e where coalesce(btrim(e->>'navn'), '') = '' or length(btrim(e->>'navn')) > 24) then
    return 'Alle managere skal have et navn på højst 24 tegn'; end if;
  if exists (select 1 from jsonb_array_elements(p_managere) e where btrim(e->>'mail') <> '' and (length(e->>'mail') > 254 or btrim(e->>'mail') !~ '^[^@[:space:]<>",;?&]+@[^@[:space:]<>",;?&]+[.][^@[:space:]<>",;?&]+$')) then
    return 'Mailadressen er ikke gyldig'; end if;
  if exists (select 1 from jsonb_array_elements(p_managere) e where btrim(e->>'mail') <> '' group by lower(btrim(e->>'mail')) having count(*) > 1) then
    return 'Mailadressen bruges allerede af en anden manager'; end if;
  delete from managerdraft.manager m where m.draft_id = d.id
    and not exists (select 1 from jsonb_array_elements(p_managere) e where (e->>'id')::int = m.id);
  for x in select * from jsonb_array_elements(p_managere) loop
    ny := nullif(btrim(x->>'mail'), '');
    if x->>'id' is null then
      insert into managerdraft.manager (draft_id, plads, navn, mail) values (d.id, i, btrim(x->>'navn'), ny);
    else
      select mail into gl from managerdraft.manager where id = (x->>'id')::int and draft_id = d.id;
      if not x ? 'mail' then ny := gl; end if;  -- en ældre udgave af siden kender ikke mail
      update managerdraft.manager set plads = i, navn = btrim(x->>'navn'), mail = ny,
        kode = case when gl is not null and lower(gl) is distinct from lower(ny) then encode(extensions.gen_random_bytes(16),'hex') else kode end
        where id = (x->>'id')::int and draft_id = d.id;
    end if;
    i := i + 1;
  end loop;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
exception when unique_violation then return 'Mailadressen bruges allerede af en anden manager';
end $$;

create function public.managerdraft_start(p_kode text, p_mulige text[]) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft;
begin
  select * into d from managerdraft.draft where kode = p_kode for update;
  if d.id is null then return 'Kun arrangøren kan starte draften'; end if;
  if d.startet then return 'Draften er startet'; end if;
  if exists (select 1 from managerdraft.manager where draft_id = d.id and mail is null) then
    return 'Alle managere skal have en mailadresse, før draften kan starte'; end if;
  if coalesce(cardinality(p_mulige), 0) not between 100 and 20000 then return 'Spillerlisten mangler'; end if;
  delete from managerdraft.mulig where draft_id = d.id;
  insert into managerdraft.mulig select distinct d.id, u from unnest(p_mulige) u;
  update managerdraft.draft set startet = true, version = version + 1 where id = d.id;
  return null;
end $$;

create function public.managerdraft_nulstil(p_kode text) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft;
begin
  select * into d from managerdraft.draft where kode = p_kode for update;
  if d.id is null then return 'Kun arrangøren kan starte forfra'; end if;
  delete from managerdraft.valg where draft_id = d.id;
  update managerdraft.draft set startet = false, version = version + 1 where id = d.id;
  return null;
end $$;

-- Opretter en ny draft med én manager og returnerer arrangørens kode. Kan kun kaldes direkte i databasen.
create function managerdraft.ny_draft(p_navn text, p_mail text) returns text
language plpgsql set search_path = '' as $$
declare k text; i int;
begin
  insert into managerdraft.draft default values returning id, kode into i, k;
  insert into managerdraft.manager (draft_id, plads, navn, mail) values (i, 0, p_navn, p_mail);
  return k;
end $$;

revoke all on all functions in schema managerdraft from public, anon, authenticated;
revoke execute on function public.managerdraft_hent(text,bigint), public.managerdraft_vaelg(text,int,text), public.managerdraft_fortryd(text,int),
  public.managerdraft_opsaet(text,jsonb), public.managerdraft_start(text,text[]), public.managerdraft_nulstil(text) from public, authenticated;
grant execute on function public.managerdraft_hent(text,bigint), public.managerdraft_vaelg(text,int,text), public.managerdraft_fortryd(text,int),
  public.managerdraft_opsaet(text,jsonb), public.managerdraft_start(text,text[]), public.managerdraft_nulstil(text) to anon;
