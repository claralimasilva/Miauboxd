-- Candidate only: preserve the deployed pre_request body and allow exactly the
-- two account routes used by the ballot. Fail closed if the expected anchor is
-- absent. Run after review of the live definition, never as an automatic deploy.
begin;
do $guard$
declare body text; anchor constant text := '''/rpc/miauboxd_social_withdraw_reviews''';
begin
 select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
 if position('''/miauboxd_award_votes''' in body)>0 or
    position('''/rpc/miauboxd_award_cast_vote''' in body)>0 then
   raise exception 'Award routes already present; inspect before retry';
 end if;
 if position(anchor in body)=0 or
    position('miau_oauth_private.app_allowed(''miauboxd'')' in body)=0 then
   raise exception 'Unexpected OAuth guard definition; manual review required';
 end if;
 execute replace(body,anchor,anchor||', ''/miauboxd_award_votes'', ''/rpc/miauboxd_award_cast_vote''');
end $guard$;
notify pgrst, 'reload schema';
commit;
