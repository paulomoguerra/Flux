create table if not exists batches (
  id bigint generated always as identity primary key,
  batch uuid not null unique,
  day date not null default current_date,
  session uuid not null,
  version text not null,
  revision text not null,
  system int not null,
  events jsonb not null
);
create index if not exists batches_day on batches (day);
create table if not exists daily (day date primary key, events int not null);
