-- Run against a fresh disposable PostgreSQL 17 database only. Synthetic data.
\set ON_ERROR_STOP on
\ir ../miauyomi-chapter-contract/fixture.sql
\ir ../miauyomi-monitor-candidate/candidate.sql
\ir candidate.sql
\ir projection.sql
\if :{?MIAU_HOSTED_FIXTURE}
reset role;
\endif
