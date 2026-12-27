-- Live-draftens database (Supabase-projektet "Claude", skema managerdraft).
-- Samlet udgave af de migrationer, hvis navne begynder med managerdraft_.
-- Tabellerne er lukkede. Siden kan kun kalde funktionerne public.managerdraft_*, og hver kræver en personlig kode.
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

-- ===== Vinterdraft og overførsel til sæsonappen =====
-- Samme draft og samme personlige links. visning afgør, om alle ser sommer- eller vinterdraften.
alter table managerdraft.draft
  add column proeve boolean not null default false,       -- testdraft: kan aldrig overføres til sæsonappen
  add column visning text not null default 'sommer' check (visning in ('sommer', 'vinter')),
  add column overfoert timestamptz,
  add column v_startet boolean not null default false,
  add column v_foer jsonb,                                 -- trupperne, da vinterdraften startede: {"<manager_id>": [spiller]}
  add column v_overfoert timestamptz,
  add column omgang int not null default 1,                -- tæller op, hver gang en draft startes forfra
  add column spil boolean not null default false,          -- prøvedraft: oprettet af en manager og ført over i prøvespillet, aldrig i det rigtige spil
  add constraint spil_er_proeve check (proeve or not spil);
alter table managerdraft.manager add column v_stilling int, add column v_sidste int,  -- tom = samme rækkefølge som plads
  add column leder boolean not null default false,  -- har selv oprettet prøvedraften og kan det samme som arrangøren
  add column computer boolean not null default false;  -- kun i prøvedrafter: serveren vælger selv den bedste ledige spiller
alter table managerdraft.mulig add column navn text, add column klub text, add column pos text, add column styrke numeric;
create table managerdraft.v_mulig (
  draft_id int not null references managerdraft.draft on delete cascade,
  id text not null check (id ~ '^(s|g:k)[0-9]{1,12}$'),
  navn text not null, klub text not null, pos text not null check (pos in ('G', 'D', 'M', 'F')),
  primary key (draft_id, id)
);
-- Trupperne lige nu. manager_id er tom, når spilleren er afgivet. Nøglen sikrer, at ingen kan stå hos to managere.
create table managerdraft.v_trup (
  draft_id int not null references managerdraft.draft on delete cascade,
  id text not null,
  manager_id int references managerdraft.manager,
  navn text not null, klub text, pos text not null check (pos in ('G', 'D', 'M', 'F')),
  primary key (draft_id, id)
);
create index on managerdraft.v_trup (manager_id);
create table managerdraft.v_valg (
  draft_id int not null references managerdraft.draft on delete cascade,
  nr int not null,
  manager_id int not null references managerdraft.manager,
  art text not null check (art in ('valg', 'pas', 'stop', 'auto')),  -- stop = færdig for i dag, auto = sprunget over bagefter
  ind text, ud text,
  tid timestamptz not null default now(),
  primary key (draft_id, nr),
  check ((art = 'valg') = (ind is not null and ud is not null))
);
create index on managerdraft.v_valg (manager_id);
alter table managerdraft.v_mulig enable row level security;
alter table managerdraft.v_trup enable row level security;
alter table managerdraft.v_valg enable row level security;

create function managerdraft.hvem(p_kode text, out draft_id int, out manager_id int, out arrangoer boolean)
language sql stable set search_path = '' as $$
  select d.id, null::int, true from managerdraft.draft d where d.kode = p_kode
  union all
  select m.draft_id, m.id, m.leder from managerdraft.manager m where m.kode = p_kode
  limit 1
$$;

-- Arrangørkoden til en draft. I en prøvedraft bruger opretteren sin egen kode som arrangør
create function managerdraft.arr(p_kode text) returns text language sql stable set search_path = '' as $$
  select coalesce((select d.kode from managerdraft.manager m join managerdraft.draft d on d.id = m.draft_id where m.kode = p_kode and m.leder), p_kode)
$$;

create function public.managerdraft_hent(p_kode text, p_version bigint default 0) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare h record; d managerdraft.draft;
begin
  select * into h from managerdraft.hvem(p_kode);
  if h.draft_id is null then return jsonb_build_object('fejl', 'Linket er ikke gyldigt'); end if;
  select * into d from managerdraft.draft where id = h.draft_id;
  if d.version = p_version then return jsonb_build_object('version', d.version); end if;
  return jsonb_build_object('version', d.version, 'type', d.visning, 'proeve', d.proeve, 'startet', case when d.visning = 'vinter' then d.v_startet else d.startet end,
    'overfoert', case when d.visning = 'vinter' then d.v_overfoert else d.overfoert end, 'arrangoer', h.arrangoer,
    'mig', (select count(*) from managerdraft.manager a join managerdraft.manager b on b.id = h.manager_id
            where a.draft_id = d.id and a.plads < b.plads) - case when h.manager_id is null then 1 else 0 end,
    'managere', (select jsonb_agg(case when h.arrangoer and not d.spil then jsonb_build_object('navn', navn, 'id', id, 'kode', kode, 'mail', mail)
                 else jsonb_build_object('navn', navn, 'computer', computer) end order by plads) from managerdraft.manager where draft_id = d.id),
    'valg', case when d.visning = 'vinter' then (select coalesce(jsonb_agg(jsonb_build_object('art', v.art, 'ind', v.ind, 'ud', v.ud, 'navn', x.navn, 'klub', x.klub, 'pos', x.pos) order by v.nr), '[]')
        from managerdraft.v_valg v left join managerdraft.v_trup x on x.draft_id = v.draft_id and x.id = v.ind where v.draft_id = d.id)
      else (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'navn', x.navn, 'klub', x.klub, 'pos', x.pos) order by v.nr), '[]')
        from managerdraft.valg v left join managerdraft.mulig x on x.draft_id = v.draft_id and x.id = v.id where v.draft_id = d.id) end)
    || case when d.visning = 'sommer' then '{}'::jsonb else  -- rækkefølgerne er numre på managerne i listen ovenfor, bedste først
      (select jsonb_build_object('stilling', jsonb_agg(nr order by v_stilling nulls last, nr), 'sidste', jsonb_agg(nr order by v_sidste nulls last, nr),
        'trupper', jsonb_agg(coalesce(d.v_foer->(id::text), '[]') order by nr))
       from (select id, v_stilling, v_sidste, row_number() over (order by plads) - 1 nr from managerdraft.manager where draft_id = d.id) q) end
    || case when not d.spil then '{}'::jsonb else jsonb_build_object('spil', true, 'leder', (select navn from managerdraft.manager where draft_id = d.id and leder),
      -- ens egen personlige kode til appen, så man kan gå videre til prøvespillet
      'app', (select a.kode from managerproeve.person() a join managerdraft.manager b on b.navn = a.navn where b.id = h.manager_id),
      'gaest', exists (select 1 from managerproeve.gaest g join managerdraft.manager b on b.navn = g.navn where b.id = h.manager_id),
      -- opretterens egne gæster: links til dem, der er med, og navne på dem, der kan inviteres igen
      'gaester', case when h.arrangoer then (select coalesce(jsonb_agg(jsonb_build_object('navn', g.navn, 'kode', g.kode) order by b.plads), '[]') from managerproeve.gaest g join managerdraft.manager b on b.navn = g.navn and b.draft_id = d.id where g.kode is not null and g.af = (select navn from managerdraft.manager where id = h.manager_id)) end,
      'ledige_gaester', case when h.arrangoer then (select coalesce(jsonb_agg(g.navn order by g.navn), '[]') from managerproeve.gaest g where g.kode is not null and g.af = (select navn from managerdraft.manager where id = h.manager_id) and g.navn not in (select navn from managerdraft.manager where draft_id = d.id)) end,
      'ledige', case when h.arrangoer then (select coalesce(jsonb_agg(a.navn order by a.navn), '[]') from managerhold.manager a where a.navn not in (select navn from managerdraft.manager where draft_id = d.id)) end) end;
end $$;

create function public.managerdraft_vaelg(p_kode text, p_nr int, p_id text) returns text
language plpgsql security definer set search_path = '' as $$
declare h record; d managerdraft.draft; n int; nr0 int; pl int; tur int; er_gk boolean; antal int; gk int; f int; dm int; ps text;
begin
  select * into h from managerdraft.hvem(p_kode);
  if h.draft_id is null then return 'Linket er ikke gyldigt'; end if;
  select * into d from managerdraft.draft where id = h.draft_id for update;
  if d.visning <> 'sommer' then return 'Arrangøren har skiftet til vinterdraften. Genindlæs siden.'; end if;
  if not d.startet then return 'Draften er ikke startet'; end if;
  select count(*) into n from managerdraft.manager where draft_id = d.id;
  select count(*) into nr0 from managerdraft.valg where draft_id = d.id;
  if nr0 >= n * 18 then return 'Draften er slut'; end if;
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
  -- Er listen fra en ældre udgave uden positioner, tæller alle spillere som forsvar, så ingen spærres med urette
  select coalesce(pos, case when er_gk then 'G' else 'D' end) into ps from managerdraft.mulig where draft_id = d.id and id = p_id;
  select count(*), count(*) filter (where q.p = 'G'), count(*) filter (where q.p = 'D'), count(*) filter (where q.p in ('D', 'M')) into antal, gk, f, dm
    from (select coalesce(m.pos, case when m.id like 'g:%' then 'G' else 'D' end) p from managerdraft.valg v join managerdraft.mulig m on m.draft_id = v.draft_id and m.id = v.id where v.manager_id = tur) q;
  -- De 18 skal kunne stille et hold: mindst 1 målmand, 3 forsvarsspillere og højst 3 angribere
  gk := gk + (ps = 'G')::int; f := f + (ps = 'D')::int; dm := dm + (ps in ('D', 'M'))::int;
  if greatest(0, 1 - gk) + greatest(0, 3 - f, 7 - dm) > 17 - antal then
    return case when gk = 0 then 'Du mangler en målmand i truppen' when f < 3 then 'Resten af truppen skal være forsvarsspillere, så du har mindst tre'
      else 'Resten af truppen skal være forsvars- eller midtbanespillere, så du kan stille et hold' end;
  end if;
  insert into managerdraft.valg (draft_id, nr, manager_id, id) values (d.id, nr0, tur, p_id);
  if d.spil then perform managerdraft.spil_videre(d); end if;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

create function public.managerdraft_fortryd(p_kode text, p_nr int) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; c int; v managerdraft.v_valg;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) for update;
  if d.id is null then return 'Kun arrangøren kan fortryde'; end if;
  if (case when d.visning = 'sommer' then d.overfoert else d.v_overfoert end) is not null then return 'Resultatet er overført og kan ikke fortrydes her'; end if;
  if d.visning = 'vinter' then
    select count(*) into c from managerdraft.v_valg where draft_id = d.id;
    if c = 0 or p_nr is distinct from c then return 'Der er kommet et nyt valg, prøv igen'; end if;
    select * into v from managerdraft.v_valg where draft_id = d.id and art <> 'auto' order by nr desc limit 1;
    if v.art = 'valg' then
      update managerdraft.v_trup set manager_id = null where draft_id = d.id and id = v.ind;
      update managerdraft.v_trup set manager_id = v.manager_id where draft_id = d.id and id = v.ud;
    end if;
    delete from managerdraft.v_valg where draft_id = d.id and nr >= v.nr;
    update managerdraft.draft set version = version + 1 where id = d.id;
    return null;
  end if;
  select count(*) into c from managerdraft.valg where draft_id = d.id;
  if c = 0 or p_nr is distinct from c then return 'Der er kommet et nyt valg, prøv igen'; end if;
  -- Computernes valg følger af det seneste valg, som et menneske har taget, så de fortrydes sammen med det
  select max(v2.nr) into c from managerdraft.valg v2 join managerdraft.manager m on m.id = v2.manager_id where v2.draft_id = d.id and not m.computer;
  if c is null then return 'Der er ikke noget valg at fortryde'; end if;
  delete from managerdraft.valg where draft_id = d.id and nr >= c;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

-- p_managere: [{"id":1,"navn":"Lars","mail":"lars@eksempel.dk"},{"navn":"Ny","mail":"ny@eksempel.dk"}] i rækkefølge.
-- Linket hører til mailadressen: skiftes en adresse ud med en anden, får manageren et nyt link, og det gamle holder op med at virke.
create function public.managerdraft_opsaet(p_kode text, p_managere jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; x jsonb; i int := 0; ny text; gl text;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) for update;
  if d.id is null or d.spil then return 'Kun arrangøren kan ændre opsætningen'; end if;
  if d.startet or d.v_startet then return 'Draften er startet'; end if;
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

-- p_liste: [{"id":"s123","navn":"...","klub":"...","pos":"D"}]. p_mulige er kun til ældre udgaver af siden.
create function public.managerdraft_start(p_kode text, p_mulige text[] default null, p_liste jsonb default null) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) for update;
  if d.id is null then return 'Kun arrangøren kan starte draften'; end if;
  if d.startet and d.visning = 'sommer' then return 'Draften er startet'; end if;
  if d.spil then
    if not (select aaben from managerproeve.status) then return 'Prøvespillet er lukket af arrangøren'; end if;
    if (select count(*) from managerdraft.manager where draft_id = d.id) < 2 then return 'Inviter mindst én mere, eller tilføj en computer, før I kan starte'; end if;
  elsif exists (select 1 from managerdraft.manager where draft_id = d.id and mail is null) then
    return 'Alle managere skal have en mailadresse, før draften kan starte'; end if;
  if coalesce(jsonb_array_length(p_liste), cardinality(p_mulige), 0) not between 100 and 20000 then return 'Spillerlisten mangler'; end if;
  if d.visning = 'vinter' then
    if p_liste is null then return 'Genindlæs siden, og prøv igen'; end if;
    return managerdraft.v_start(d, p_liste);
  end if;
  delete from managerdraft.mulig where draft_id = d.id;
  if p_liste is null then insert into managerdraft.mulig (draft_id, id) select distinct d.id, u from unnest(p_mulige) u;
  else insert into managerdraft.mulig (draft_id, id, navn, klub, pos, styrke)
    select distinct on (e->>'id') d.id, e->>'id', e->>'navn', e->>'klub', e->>'pos', case when d.spil then (e->>'styrke')::numeric end from jsonb_array_elements(p_liste) e; end if;
  if d.spil then
    if exists (select 1 from managerdraft.manager where draft_id = d.id and computer) and not exists (select 1 from managerdraft.mulig where draft_id = d.id and styrke > 0) then
      raise exception 'Spillernes styrke mangler'; end if;
    perform managerdraft.spil_videre(d);
  end if;
  update managerdraft.draft set startet = true, version = version + 1 where id = d.id;
  return null;
end $$;

create function public.managerdraft_nulstil(p_kode text) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) for update;
  if d.id is null then return 'Kun arrangøren kan starte forfra'; end if;
  if d.visning = 'vinter' then
    if d.v_startet and d.v_overfoert is null then perform managerdraft.v_laas(d, false); end if;
    delete from managerdraft.v_valg where draft_id = d.id;
    delete from managerdraft.v_trup where draft_id = d.id;
    update managerdraft.draft set v_startet = false, v_foer = null, v_overfoert = null, omgang = omgang + 1, version = version + 1 where id = d.id;
    return null;
  end if;
  if d.v_startet then return 'Vinterdraften er i gang. Start den forfra først.'; end if;
  delete from managerdraft.valg where draft_id = d.id;
  update managerdraft.draft set startet = false, overfoert = null, omgang = omgang + 1, version = version + 1 where id = d.id;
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

-- Hvem har vintervalg nr. p_nr (fra 0)? Regelsættet: runde 1 sidste i stillingen først, runde 2 førende først,
-- runde 3 og 5 sommerdraftens rækkefølge bagfra, runde 4 og 6 sommerdraftens rækkefølge forfra.
create function managerdraft.v_tur(p_draft int, p_nr int) returns int language sql stable set search_path = '' as $$
  with m as (select id, row_number() over (order by v_stilling nulls last, plads) s, row_number() over (order by v_sidste nulls last, plads) p, count(*) over () n
    from managerdraft.manager where draft_id = p_draft),
  r as (select id, n, p_nr / n + 1 runde, case when p_nr / n = 0 then n + 1 - s when p_nr / n = 1 then s when (p_nr / n) % 2 = 0 then n + 1 - p else p end nr from m)
  select id from r where nr = p_nr % n + 1 and runde <= 6
$$;

create function public.managerdraft_visning(p_kode text, p_type text) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) for update;
  if d.id is null or d.spil then return 'Kun arrangøren kan skifte draft'; end if;
  if p_type is null or p_type not in ('sommer', 'vinter') then return 'Ukendt draft'; end if;
  update managerdraft.draft set visning = p_type, version = version + 1 where id = d.id;
  return null;
end $$;

-- Rækkefølgerne som lister af manager-id, bedste først
create function public.managerdraft_vinter_orden(p_kode text, p_stilling int[], p_sidste int[]) returns text
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; ids int[];
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) for update;
  if d.id is null then return 'Kun arrangøren kan ændre rækkefølgen'; end if;
  if d.v_startet then return 'Vinterdraften er startet'; end if;
  select array_agg(id order by id) into ids from managerdraft.manager where draft_id = d.id;
  if array(select unnest(p_stilling) order by 1) is distinct from ids or array(select unnest(p_sidste) order by 1) is distinct from ids then return 'Managerne er ændret, prøv igen'; end if;
  update managerdraft.manager set v_stilling = array_position(p_stilling, id), v_sidste = array_position(p_sidste, id) where draft_id = d.id;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

-- Lukker for bytter i sæsonappen, mens vinterdraften er i gang. Returnerer en fejltekst, hvis det ikke kan lade sig gøre.
create function managerdraft.v_laas(d managerdraft.draft, p boolean) returns text language plpgsql set search_path = '' as $$
declare f text;
begin
  if d.proeve or to_regprocedure('managerhold.vinter_laas(boolean)') is null then return null; end if;
  execute 'select managerhold.vinter_laas($1)' into f using p;
  return f;
end $$;

create function managerdraft.v_start(d managerdraft.draft, p_liste jsonb) returns text
language plpgsql set search_path = '' as $$
declare a jsonb; m record; x jsonb; s jsonb; i int := 0; nyid text; navne text; laas text;
begin
  if d.v_startet then return 'Vinterdraften er startet'; end if;
  if to_regprocedure('managerhold.til_draft()') is null then return 'Sæsonappen er ikke klar til vinterdraften endnu'; end if;
  execute 'select managerhold.til_draft()' into a;
  if exists (select 1 from jsonb_array_elements(a) y where jsonb_typeof(y->'gk') is distinct from 'array' or jsonb_typeof(y->'spillere') is distinct from 'array') then
    return 'Der er ingen hold i sæsonappen endnu. Vinterdraften kan starte, når sommerdraften er ført over til appen.'; end if;
  if d.proeve then
    if (select count(*) from managerdraft.manager where draft_id = d.id) > jsonb_array_length(a) then
      return 'Testdraften kan højst have ' || jsonb_array_length(a) || ' managere om vinteren'; end if;
  else
    select string_agg(navn, ', ') into navne from managerdraft.manager where draft_id = d.id
      and lower(navn) not in (select lower(y->>'navn') from jsonb_array_elements(a) y);
    if navne is not null then return 'Findes ikke i sæsonappen med samme navn: ' || navne; end if;
    select string_agg(y->>'navn', ', ') into navne from jsonb_array_elements(a) y
      where lower(y->>'navn') not in (select lower(navn) from managerdraft.manager where draft_id = d.id);
    if navne is not null then return 'Har en trup i sæsonappen, men mangler i draften: ' || navne; end if;
  end if;
  laas := managerdraft.v_laas(d, true);
  if laas is not null then return laas; end if;
  delete from managerdraft.v_mulig where draft_id = d.id;
  delete from managerdraft.v_trup where draft_id = d.id;
  insert into managerdraft.v_mulig (draft_id, id, navn, klub, pos)
    select distinct on (e->>'id') d.id, e->>'id', e->>'navn', e->>'klub', e->>'pos' from jsonb_array_elements(p_liste) e;
  for m in select * from managerdraft.manager where draft_id = d.id order by plads loop
    -- I en testdraft får managerne trupperne fra sæsonappen på skift, uanset navn
    if d.proeve then x := a->i; else select y into x from jsonb_array_elements(a) y where lower(y->>'navn') = lower(m.navn); end if;
    i := i + 1;
    for s in select y || '{"pos":"G"}' from jsonb_array_elements(x->'gk') y union all select y from jsonb_array_elements(x->'spillere') y where y->>'tribune' is distinct from 'true' loop
      -- Find spilleren i den friske liste: på id, så navn og klub, så navn alene, hvis kun én hedder det
      select id into nyid from managerdraft.v_mulig where draft_id = d.id and id = s->>'id';
      if nyid is null then select min(id) into nyid from managerdraft.v_mulig where draft_id = d.id and lower(navn) = lower(s->>'navn')
        and (pos = 'G') = (s->>'pos' = 'G') and (pos = 'G' or lower(klub) = lower(s->>'klub')) having count(*) = 1; end if;
      if nyid is null then select min(id) into nyid from managerdraft.v_mulig where draft_id = d.id and lower(navn) = lower(s->>'navn')
        and (pos = 'G') = (s->>'pos' = 'G') having count(*) = 1; end if;
      if nyid is null or exists (select 1 from managerdraft.v_trup where draft_id = d.id and id = nyid) then
        nyid := 'u:' || md5(m.id || ' ' || (s->>'navn') || (s->>'pos')); end if;
      insert into managerdraft.v_trup (draft_id, id, manager_id, navn, klub, pos)
        select d.id, nyid, m.id, s->>'navn', coalesce((select klub from managerdraft.v_mulig where draft_id = d.id and id = nyid), s->>'klub'), s->>'pos';
    end loop;
  end loop;
  update managerdraft.draft set v_startet = true, version = version + 1, v_foer = (select jsonb_object_agg(q.manager_id, q.l) from
    (select manager_id, jsonb_agg(jsonb_build_object('id', id, 'navn', navn, 'klub', klub, 'pos', pos) order by position(pos in 'GDMF'), navn) l
     from managerdraft.v_trup where draft_id = d.id group by 1) q) where id = d.id;
  return null;
end $$;

-- Vælg p_ind og afgiv p_ud. Uden spillere meldes pas i runden, og med p_stop resten af draften.
create function public.managerdraft_vinter_vaelg(p_kode text, p_nr int, p_ind text, p_ud text, p_stop boolean default false) returns text
language plpgsql security definer set search_path = '' as $$
declare h record; d managerdraft.draft; nr0 int; tur int; u managerdraft.v_trup; n managerdraft.v_mulig; foer record; efter record;
begin
  select * into h from managerdraft.hvem(p_kode);
  if h.draft_id is null then return 'Linket er ikke gyldigt'; end if;
  select * into d from managerdraft.draft where id = h.draft_id for update;
  if d.visning <> 'vinter' or not d.v_startet then return 'Vinterdraften er ikke startet'; end if;
  select count(*) into nr0 from managerdraft.v_valg where draft_id = d.id;
  tur := managerdraft.v_tur(d.id, nr0);
  if tur is null then return 'Vinterdraften er slut'; end if;
  if p_nr is distinct from nr0 then return 'Der er kommet et nyt valg, prøv igen'; end if;
  if not h.arrangoer and h.manager_id <> tur then return 'Det er ikke din tur'; end if;
  if p_ind is null and p_ud is null then
    insert into managerdraft.v_valg (draft_id, nr, manager_id, art) values (d.id, nr0, tur, case when p_stop then 'stop' else 'pas' end);
  else
    select * into u from managerdraft.v_trup where draft_id = d.id and id = p_ud and manager_id = tur;
    if u.id is null then return 'Vælg en spiller fra din egen trup, som du afgiver'; end if;
    select * into n from managerdraft.v_mulig where draft_id = d.id and id = p_ind;
    if n.id is null then return 'Ukendt valg'; end if;
    n.pos := coalesce((select pos from managerdraft.v_trup where draft_id = d.id and id = p_ind), n.pos);  -- sæsonappens position gælder for afgivne spillere
    if exists (select 1 from managerdraft.v_trup where draft_id = d.id and id = p_ind and manager_id is not null) then
      return case when n.pos = 'G' then 'Målmanden er taget' else 'Spilleren er taget' end; end if;
    if exists (select 1 from managerdraft.v_valg where draft_id = d.id and manager_id = tur and ud = p_ind) then return 'Du har selv afgivet den spiller i denne draft'; end if;
    select count(*) filter (where pos = 'G') g, count(*) filter (where pos = 'D') f, count(*) filter (where pos in ('D', 'M')) dm into foer
      from managerdraft.v_trup where manager_id = tur;
    select count(*) filter (where pos = 'G') g, count(*) filter (where pos = 'D') f, count(*) filter (where pos in ('D', 'M')) dm into efter
      from (select pos from managerdraft.v_trup where manager_id = tur and id <> u.id union all select n.pos) q;
    if efter.g < 1 then return 'Du skal have mindst én målmand i truppen'; end if;
    if efter.f < least(3, foer.f) then return 'Du skal have mindst tre forsvarsspillere i truppen'; end if;
    if efter.dm < least(7, foer.dm) then return 'Du skal have mindst syv forsvars- og midtbanespillere for at kunne stille et hold'; end if;
    update managerdraft.v_trup set manager_id = null where draft_id = d.id and id = u.id;
    insert into managerdraft.v_trup (draft_id, id, manager_id, navn, klub, pos) values (d.id, n.id, tur, n.navn, n.klub, n.pos)
      on conflict (draft_id, id) do update set manager_id = excluded.manager_id;
    insert into managerdraft.v_valg (draft_id, nr, manager_id, art, ind, ud) values (d.id, nr0, tur, 'valg', n.id, u.id);
  end if;
  loop  -- spring dem over, der har meldt sig færdige
    nr0 := nr0 + 1; tur := managerdraft.v_tur(d.id, nr0);
    exit when tur is null or not exists (select 1 from managerdraft.v_valg where draft_id = d.id and manager_id = tur and art = 'stop');
    insert into managerdraft.v_valg (draft_id, nr, manager_id, art) values (d.id, nr0, tur, 'auto');
  end loop;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

-- En gæst er en ven uden for det rigtige spil. Gæster findes kun i prøven og hører til den manager, der har tilføjet dem.
create table managerproeve.gaest (
  navn text primary key check (length(navn) between 1 and 24 and navn !~* '^computer'),
  kode text unique default encode(extensions.gen_random_bytes(16), 'hex'),  -- tom, når arrangøren har fjernet gæsten. Navnet bliver, så drafter og prøvespil kan gøres færdige
  af text not null,
  oprettet timestamptz not null default now()
);
create unique index gaest_navn_unik on managerproeve.gaest (lower(navn));
alter table managerproeve.gaest enable row level security;
revoke all on managerproeve.gaest from public, anon, authenticated;
-- Alle, der kan være med i prøven: det rigtige spils managere og gæsterne
create function managerproeve.person() returns table (navn text, kode text, gaest boolean) language sql stable set search_path = '' as $$
  select m.navn, m.kode, false from managerhold.manager m
  union all select g.navn, g.kode, true from managerproeve.gaest g where lower(g.navn) not in (select lower(m.navn) from managerhold.manager m)
$$;
revoke all on function managerproeve.person() from public, anon, authenticated;

-- Resultatet af den viste draft, som sæsonappen modtager det
create function managerdraft.resultat(d managerdraft.draft) returns jsonb
language sql stable set search_path = '' as $$
  with alle as (
    select v.manager_id, m.id, m.navn, m.klub, m.pos, v.nr
      from managerdraft.valg v join managerdraft.mulig m on m.draft_id = v.draft_id and m.id = v.id where v.draft_id = d.id and d.visning = 'sommer' and v.nr < 18 * (select count(*) from managerdraft.manager where draft_id = d.id)
    union all
    select manager_id, id, navn, klub, pos, position(pos in 'GDMF') from managerdraft.v_trup where draft_id = d.id and manager_id is not null and d.visning = 'vinter')
  select jsonb_build_object('draft', d.id, 'type', d.visning, 'test', d.proeve, 'omgang', d.omgang,
    'valg', case when d.visning = 'sommer' then (select jsonb_agg(jsonb_build_object('nr', v.nr, 'runde', v.nr / (select count(*) from managerdraft.manager where draft_id = d.id) + 1, 'manager', a.navn, 'navn', m.navn) order by v.nr)
        from managerdraft.valg v join managerdraft.manager a on a.id = v.manager_id join managerdraft.mulig m on m.draft_id = v.draft_id and m.id = v.id where v.draft_id = d.id)
      else (select coalesce(jsonb_agg(jsonb_build_object('nr', v.nr, 'runde', v.nr / (select count(*) from managerdraft.manager where draft_id = d.id) + 1, 'manager', a.navn, 'navn', i.navn, 'ud', u.navn) order by v.nr), '[]')
        from managerdraft.v_valg v join managerdraft.manager a on a.id = v.manager_id join managerdraft.v_trup i on i.draft_id = v.draft_id and i.id = v.ind join managerdraft.v_trup u on u.draft_id = v.draft_id and u.id = v.ud where v.draft_id = d.id) end,
    'managere', jsonb_agg(jsonb_build_object('navn', a.navn, 'kode', case when d.spil then (select h.kode from managerproeve.person() h where h.navn = a.navn) else a.kode end,
      'gk', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'navn', x.navn) order by nr), '[]') from alle x where x.manager_id = a.id and pos = 'G'),
      'spillere', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'navn', x.navn, 'klub', klub, 'pos', pos) order by nr, x.navn), '[]') from alle x where x.manager_id = a.id and pos <> 'G'))
    || case when d.visning = 'sommer' then '{}'::jsonb else jsonb_build_object(
      'foer', (select jsonb_agg(f->>'navn') from jsonb_array_elements(d.v_foer->(a.id::text)) f),
      'ind', (select coalesce(jsonb_agg(navn), '[]') from alle where manager_id = a.id and alle.id not in (select f->>'id' from jsonb_array_elements(d.v_foer->(a.id::text)) f)),
      'ud', (select coalesce(jsonb_agg(f->>'navn'), '[]') from jsonb_array_elements(d.v_foer->(a.id::text)) f where f->>'id' not in (select x.id from alle x where x.manager_id = a.id))) end
    || case when a.computer then '{"computer": true}'::jsonb else '{}' end
    order by a.plads)) from managerdraft.manager a where a.draft_id = d.id
$$;

-- Uden p_bekraeft vises kun, hvad der vil ske
create function public.managerdraft_overfoer(p_kode text, p_bekraeft boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; svar jsonb; n int;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) for update;
  if d.id is null then return '{"fejl":"Kun arrangøren kan overføre resultatet"}'; end if;
  if d.spil then
    if (select count(*) from managerdraft.valg where draft_id = d.id) < 18 * (select count(*) from managerdraft.manager where draft_id = d.id) then return '{"fejl":"Draften er ikke slut endnu"}'; end if;
    svar := jsonb_build_object('fejl', managerdraft.spil_send(d));
    return case when svar->>'fejl' is null then '{"linjer":[]}'::jsonb else svar end;
  end if;
  if d.proeve then return '{"fejl":"Det er en testdraft, så resultatet kan ikke overføres til sæsonappen"}'; end if;
  if (case when d.visning = 'sommer' then d.overfoert else d.v_overfoert end) is not null then return '{"fejl":"Resultatet er allerede overført"}'; end if;
  select count(*) into n from managerdraft.manager where draft_id = d.id;
  if (case when d.visning = 'sommer' then (select count(*) from managerdraft.valg where draft_id = d.id) < 18 * n
     else not d.v_startet or (select count(*) from managerdraft.v_valg where draft_id = d.id) < 6 * n end) then return '{"fejl":"Draften er ikke slut endnu"}'; end if;
  if d.visning = 'sommer' and exists (select 1 from managerdraft.mulig where draft_id = d.id and navn is null) then return '{"fejl":"Draften blev startet på en ældre udgave af siden og kan ikke overføres"}'; end if;
  if to_regprocedure('managerhold.modtag_draft(jsonb,boolean)') is null then return '{"fejl":"Sæsonappen er ikke klar til at modtage resultatet endnu"}'; end if;
  execute 'select managerhold.modtag_draft($1, $2)' into svar using managerdraft.resultat(d), coalesce(p_bekraeft, false);
  if p_bekraeft and svar->>'fejl' is null then
    update managerdraft.draft set version = version + 1, overfoert = case when visning = 'sommer' then now() else overfoert end,
      v_overfoert = case when visning = 'vinter' then now() else v_overfoert end where id = d.id;
  end if;
  return svar;
end $$;

-- Fortryder arrangøren en overførsel i sæsonappen, åbner draften igen, så den kan rettes og overføres på ny
create function managerdraft.v_fortrudt() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update managerdraft.draft set version = version + 1, overfoert = case when new.type = 'sommer' then null else overfoert end,
    v_overfoert = case when new.type = 'vinter' then null else v_overfoert end where id = new.draft_id;
  return null;
end $$;
do $$ begin
  if to_regclass('managerhold.overfoersel') is not null then
    create trigger draft_fortrudt after update of fortrudt on managerhold.overfoersel for each row when (old.fortrudt is null and new.fortrudt is not null) execute function managerdraft.v_fortrudt();
  end if;
end $$;

-- ===== Prøvedraft: appens managere drafter mod hinanden og spiller videre i prøvespillet =====
-- Fører en færdig prøvedraft over i prøvespillet. Går det galt, bliver valgene stående, og opretteren kan prøve igen.
create function managerdraft.spil_send(d managerdraft.draft) returns text language plpgsql set search_path = '' as $$
declare svar jsonb;
begin
  if not d.spil then return 'Kun en prøvedraft kan føres over i prøvespillet'; end if;
  if (select overfoert from managerdraft.draft where id = d.id) is not null then return null; end if;
  begin
    execute 'select managerproeve.modtag_draft($1, true)' into svar using managerdraft.resultat(d) || '{"slags":"proeve"}';
  exception when others then
    raise warning 'prøvedraft %: %', d.id, sqlerrm; return 'Holdene kunne ikke føres over i prøvespillet. Prøv igen om lidt.';
  end;
  if svar->>'fejl' is not null then return svar->>'fejl'; end if;
  update managerdraft.draft set overfoert = now(), version = version + 1 where id = d.id;
  return null;
end $$;

-- Lader computerne vælge, til det er et menneskes tur, og fører holdene over, når draften er slut.
-- En computer tager den stærkeste ledige inden for reglerne i managerdraft_vaelg og et loft pr. position, så de første 11
-- kan danne et stærkt starthold, og resten er reserver til alle positioner. Loftet er det samme som for prøvespillets computerhold.
create function managerdraft.spil_videre(d managerdraft.draft) returns void language plpgsql set search_path = '' as $$
declare n int; i int; tur record; h record; x text;
begin
  select count(*) into n from managerdraft.manager where draft_id = d.id;
  select count(*) into i from managerdraft.valg where draft_id = d.id;
  while i < n * 18 loop
    select id, computer into tur from managerdraft.manager where draft_id = d.id order by plads offset case when i / n % 2 = 0 then i % n else n - 1 - i % n end limit 1;
    exit when not tur.computer;
    select count(*) antal, count(*) filter (where m.pos = 'G') g, count(*) filter (where m.pos = 'D') f, count(*) filter (where m.pos in ('D', 'M')) dm into h
      from managerdraft.valg v join managerdraft.mulig m on m.draft_id = v.draft_id and m.id = v.id where v.manager_id = tur.id;
    select m.id into x from managerdraft.mulig m where m.draft_id = d.id and not exists (select 1 from managerdraft.valg v where v.draft_id = d.id and v.id = m.id)
      and case m.pos when 'G' then h.g when 'D' then h.f when 'M' then h.dm - h.f else h.antal - h.g - h.dm end
          < (case when h.antal < 11 then '{"G":1,"D":4,"M":5,"F":3}' else '{"G":2,"D":6,"M":6,"F":4}' end::jsonb ->> m.pos)::int
        and greatest(0, 1 - h.g - (m.pos = 'G')::int) + greatest(0, 3 - h.f - (m.pos = 'D')::int, 7 - h.dm - (m.pos in ('D', 'M'))::int) <= 17 - h.antal
      order by m.styrke desc nulls last, m.id limit 1;
    if x is null then raise exception 'Der er ingen ledig spiller til computeren'; end if;
    insert into managerdraft.valg (draft_id, nr, manager_id, id) values (d.id, i, tur.id, x);
    i := i + 1;
  end loop;
  if i = n * 18 then perform managerdraft.spil_send(d); end if;
end $$;

-- p_kode er managerens personlige kode til appen
create function public.managerdraft_mine(p_kode text) returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_build_object('egen', a.navn, 'gaest', a.gaest, 'aaben', (select aaben from managerproeve.status), 'drafter', (select coalesce(jsonb_agg(jsonb_build_object(
      'kode', m.kode, 'leder', (select navn from managerdraft.manager where draft_id = d.id and leder), 'managere', q.navne, 'startet', d.startet, 'slut', d.startet and q.v >= q.n * 18,
      'overfoert', d.overfoert, 'oprettet', d.oprettet, 'min_tur', d.startet and q.v < q.n * 18 and q.mig = case when q.v / q.n % 2 = 0 then q.v % q.n else q.n - 1 - q.v % q.n end) order by d.id desc), '[]')
    from managerdraft.manager m join managerdraft.draft d on d.id = m.draft_id and d.spil
    cross join lateral (select (select count(*) from managerdraft.valg where draft_id = d.id) v, count(*) n, jsonb_agg(navn order by plads) navne, count(*) filter (where plads < m.plads) mig from managerdraft.manager where draft_id = d.id) q
    where m.navn = a.navn)) from managerproeve.person() a where a.kode = p_kode), '{"fejl":"Dit personlige link er ikke gyldigt"}')
$$;

create function public.managerdraft_ny(p_kode text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare a text; i int; k text;
begin
  select navn into a from managerhold.manager where kode = p_kode for update;
  if a is null then return '{"fejl":"Dit personlige link er ikke gyldigt"}'; end if;
  if not (select aaben from managerproeve.status) then return '{"fejl":"Prøvespillet er lukket af arrangøren"}'; end if;
  if (select count(*) from managerdraft.manager m join managerdraft.draft d on d.id = m.draft_id where d.spil and m.leder and m.navn = a and d.overfoert is null) >= 3 then
    return '{"fejl":"Du har allerede tre prøvedrafter, der ikke er færdige. Slet en af dem først."}'; end if;
  insert into managerdraft.draft (proeve, spil) values (true, true) returning id into i;
  insert into managerdraft.manager (draft_id, plads, navn, leder) values (i, 0, a, true) returning kode into k;
  return jsonb_build_object('kode', k);
end $$;

-- Hele listen af deltagere i den rækkefølge, de vælger. "Computer 1", "Computer 2" osv. er computere
create function public.managerdraft_deltagere(p_kode text, p_navne text[]) returns text language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) and spil for update;
  if d.id is null then return 'Kun den, der har oprettet draften, kan ændre den'; end if;
  if d.startet then return 'Draften er startet'; end if;
  if (select count(distinct x) from unnest(p_navne) x) is distinct from cardinality(p_navne)::bigint or cardinality(p_navne) > 20 then return 'Den samme manager står to gange'; end if;
  if not (select navn from managerdraft.manager where draft_id = d.id and leder) = any (p_navne) then return 'Du skal selv være med'; end if;
  if exists (select 1 from unnest(p_navne) x where x is null or x !~ '^Computer [1-9][0-9]?$' and x not in (select navn from managerhold.manager)
    and x not in (select g.navn from managerproeve.gaest g join managerdraft.manager m on m.navn = g.af and m.draft_id = d.id and m.leder where g.kode is not null or g.navn in (select navn from managerdraft.manager where draft_id = d.id))) then return 'En af managerne findes ikke i appen'; end if;
  delete from managerdraft.manager where draft_id = d.id and navn <> all (p_navne);
  update managerdraft.manager set plads = array_position(p_navne, navn) - 1 where draft_id = d.id;
  insert into managerdraft.manager (draft_id, plads, navn, computer) select d.id, o - 1, x, x not in (select navn from managerproeve.person()) from unnest(p_navne) with ordinality q (x, o) where x not in (select navn from managerdraft.manager where draft_id = d.id);
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

-- Opretteren tilføjer en ven uden for det rigtige spil. Vennen får sit eget link og kommer med i draften med det samme
create function public.managerdraft_gaest(p_kode text, p_navn text) returns text language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; a text; x text := regexp_replace(btrim(p_navn), '\s+', ' ', 'g');
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) and spil for update;
  select navn into a from managerdraft.manager where draft_id = d.id and leder;
  if a is null then return 'Kun den, der har oprettet draften, kan tilføje en ven'; end if;
  if d.startet then return 'Draften er startet'; end if;
  if coalesce(x, '') = '' or length(x) > 24 or x ~ '[[:cntrl:]<>]' then return 'Skriv et navn på højst 24 tegn'; end if;
  if x ~* '^computer' then return 'Navnet må ikke begynde med Computer'; end if;
  if exists (select 1 from managerproeve.person() p where lower(p.navn) = lower(x)) or exists (select 1 from managerproeve.gaest where lower(navn) = lower(x)) then return 'Navnet er allerede i brug. Tilføj fx et bogstav fra efternavnet.'; end if;
  if (select count(*) from managerdraft.manager where draft_id = d.id) >= 20 then return 'Der kan højst være 20 med'; end if;
  if (select count(*) from managerproeve.gaest where af = a and kode is not null) >= 10 then return 'Du kan højst have 10 venner. Slet en, der ikke er med mere.'; end if;
  insert into managerproeve.gaest (navn, af) values (x, a);
  insert into managerdraft.manager (draft_id, plads, navn) select d.id, max(plads) + 1, x from managerdraft.manager where draft_id = d.id;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
exception when unique_violation then return 'Navnet er allerede i brug. Tilføj fx et bogstav fra efternavnet.';
end $$;

-- Sletter en af opretterens gæster, som ikke er med i en draft eller et prøvespil
create function public.managerdraft_gaest_slet(p_kode text, p_navn text) returns text language plpgsql security definer set search_path = '' as $$
declare d managerdraft.draft; a text;
begin
  select * into d from managerdraft.draft where kode = managerdraft.arr(p_kode) and spil for update;
  select navn into a from managerdraft.manager where draft_id = d.id and leder;
  if a is null or not exists (select 1 from managerproeve.gaest where navn = p_navn and af = a) then return 'Du kan kun slette venner, du selv har tilføjet'; end if;
  if exists (select 1 from managerdraft.manager m join managerdraft.draft e on e.id = m.draft_id where m.navn = p_navn and e.spil) or exists (select 1 from managerproeve.deltager where navn = p_navn) then
    return p_navn || ' er med i en draft eller et prøvespil og kan ikke slettes'; end if;
  delete from managerproeve.gaest where navn = p_navn and af = a;
  update managerdraft.draft set version = version + 1 where id = d.id;
  return null;
end $$;

create function public.managerdraft_slet(p_kode text) returns text language plpgsql security definer set search_path = '' as $$
begin
  delete from managerdraft.draft where kode = managerdraft.arr(p_kode) and kode <> p_kode and spil;
  return case when found then null else 'Kun den, der har oprettet draften, kan slette den' end;
end $$;

-- ===== Besked på telefonen, når det er ens tur =====
-- Genbruger sæsonappens beskeder (skemaet managerpush), så kun de telefoner, der selv har slået dem til, får noget.
alter table managerdraft.manager add column sidst_set timestamptz;  -- hvornår manageren sidst havde draften fremme på skærmen
alter table managerdraft.draft add column varslet text;             -- den tur, der sidst er givet besked om: "omgang type nr"

-- Siden kalder denne, mens den er fremme på skærmen. Svarer, om manageren har slået beskeder til i appen.
create function public.managerdraft_sidst(p_kode text) returns jsonb language sql security definer set search_path = '' as $$
  update managerdraft.manager m set sidst_set = now() where kode = p_kode
    returning jsonb_build_object('besked', exists (select 1 from managerpush.abonnement a where a.manager = m.navn))
$$;

-- Kører hvert minut. Den, der har tur, får én besked pr. tur, og kun hvis han eller hun ikke har set turen på siden.
-- De første 30 sekunder springes over, så siden kan nå at melde, at den er fremme.
create function managerdraft.varsl_tur() returns int language plpgsql set search_path = '' as $$
declare d managerdraft.draft; m managerdraft.manager; n int; nr int; t timestamptz; noegle text; antal int := 0;
begin
  for d in select * from managerdraft.draft where case when visning = 'vinter' then v_startet and v_overfoert is null else startet and overfoert is null end
      and (not proeve or spil and (select aaben from managerproeve.status)) for update skip locked loop
    select count(*) into n from managerdraft.manager where draft_id = d.id;
    if d.visning = 'vinter' then
      select count(*), max(tid) into nr, t from managerdraft.v_valg where draft_id = d.id;
      select * into m from managerdraft.manager where id = managerdraft.v_tur(d.id, nr);
    else
      select count(*), max(tid) into nr, t from managerdraft.valg where draft_id = d.id;
      select * into m from managerdraft.manager where draft_id = d.id and nr < n * 18 order by plads offset case when nr / n % 2 = 0 then nr % n else n - 1 - nr % n end limit 1;
    end if;
    noegle := concat_ws(' ', d.omgang, d.visning, nr);
    continue when m.id is null or m.computer or d.varslet = noegle or t > now() - interval '30 seconds';
    if m.sidst_set is null or m.sidst_set < coalesce(t, now() - interval '40 seconds') then
      continue when not exists (select 1 from managerpush.abonnement where manager = m.navn);
      perform net.http_post(url := 'https://spihvuokluprvafmchvn.supabase.co/functions/v1/managerspil-paamind', headers := '{"Content-Type":"application/json"}'::jsonb,
        body := jsonb_build_object('handling', 'besked', 'kode', (select kode from managerpush.indstilling), 'til', jsonb_build_array(m.navn), 'slags', 'draft', 'link', '../#' || m.kode,
          'titel', case when d.spil then 'Din tur i prøvedraften' when d.visning = 'vinter' then 'Din tur i vinterdraften' else 'Din tur i draften' end,
          'tekst', format('Runde %s af %s. ', nr / n + 1, case when d.visning = 'vinter' then 6 else 18 end) || case when d.visning = 'vinter' then 'Hent en ny spiller, eller meld pas.' else 'Tryk her, og vælg din næste spiller.' end),
        timeout_milliseconds := 30000);
      antal := antal + 1;
    end if;
    update managerdraft.draft set varslet = noegle where id = d.id;
  end loop;
  -- pg_cron skriver en linje pr. kørsel, så jobbets egne gamle linjer ryddes en gang i timen
  if extract(minute from now()) = 0 and to_regclass('cron.job_run_details') is not null then
    execute $q$delete from cron.job_run_details where jobid = (select jobid from cron.job where jobname = 'managerdraft_tur') and end_time < now() - interval '1 day'$q$;
  end if;
  return antal;
end $$;
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then perform cron.schedule('managerdraft_tur', '* * * * *', 'select managerdraft.varsl_tur()'); end if;
end $$;

revoke all on all functions in schema managerdraft from public, anon, authenticated;
revoke execute on function public.managerdraft_hent(text,bigint), public.managerdraft_vaelg(text,int,text), public.managerdraft_fortryd(text,int),
  public.managerdraft_opsaet(text,jsonb), public.managerdraft_start(text,text[],jsonb), public.managerdraft_nulstil(text), public.managerdraft_visning(text,text),
  public.managerdraft_vinter_orden(text,int[],int[]), public.managerdraft_vinter_vaelg(text,int,text,text,boolean), public.managerdraft_overfoer(text,boolean),
  public.managerdraft_mine(text), public.managerdraft_ny(text), public.managerdraft_deltagere(text,text[]), public.managerdraft_slet(text), public.managerdraft_sidst(text), public.managerdraft_gaest(text,text), public.managerdraft_gaest_slet(text,text)
  from public, authenticated;
grant execute on function public.managerdraft_hent(text,bigint), public.managerdraft_vaelg(text,int,text), public.managerdraft_fortryd(text,int),
  public.managerdraft_opsaet(text,jsonb), public.managerdraft_start(text,text[],jsonb), public.managerdraft_nulstil(text), public.managerdraft_visning(text,text),
  public.managerdraft_vinter_orden(text,int[],int[]), public.managerdraft_vinter_vaelg(text,int,text,text,boolean), public.managerdraft_overfoer(text,boolean),
  public.managerdraft_mine(text), public.managerdraft_ny(text), public.managerdraft_deltagere(text,text[]), public.managerdraft_slet(text), public.managerdraft_sidst(text), public.managerdraft_gaest(text,text), public.managerdraft_gaest_slet(text,text) to anon;
