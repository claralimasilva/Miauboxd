-- Permit the approved 2026 pilot to publish at its opening instant.
-- Other editions retain the existing publish-before-opening rule.
begin;
do $calendar$
declare body text; old_rule constant text := 'if clock_timestamp() >= new.opens_at then raise exception ''Publish before opening''; end if;';
 new_rule constant text := 'if clock_timestamp() >= new.opens_at and (new.year <> 2026 or clock_timestamp() >= new.closes_at) then raise exception ''Publication window closed''; end if;';
begin
 select pg_get_functiondef('miauboxd_award_private.guard_edition()'::regprocedure) into body;
 if position(old_rule in body)=0 then raise exception 'Unexpected edition guard; review'; end if;
 execute replace(body,old_rule,new_rule);
end $calendar$;
commit;
