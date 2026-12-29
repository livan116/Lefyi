BEGIN;
CREATE TABLE seat_layout_version (
 organization_id uuid NOT NULL, branch_id uuid NOT NULL, seat_id uuid NOT NULL,
 version integer NOT NULL CHECK(version>0), actor text NOT NULL, request_key uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 floor_name text NOT NULL CHECK(length(floor_name) BETWEEN 1 AND 32),
 room text NOT NULL CHECK(length(room) BETWEEN 1 AND 32),
 grid_row integer NOT NULL CHECK(grid_row BETWEEN 1 AND 30),
 grid_col integer NOT NULL CHECK(grid_col BETWEEN 1 AND 30),
 attributes text[] NOT NULL CHECK(attributes <@ ARRAY['AC','Window','Socket','Private cabin']),
 PRIMARY KEY(seat_id,version), UNIQUE(actor,request_key),
 FOREIGN KEY(organization_id,branch_id,seat_id) REFERENCES seat(organization_id,branch_id,id),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access
);
CREATE INDEX layout_branch ON seat_layout_version(branch_id,seat_id,version DESC);
ALTER TABLE seat_layout_version ENABLE ROW LEVEL SECURITY;
CREATE POLICY layout_read ON seat_layout_version FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=seat_layout_version.branch_id AND a.organization_id=seat_layout_version.organization_id
 AND a.principal=current_setting('app.principal',true) AND a.role IN ('owner','staff','manager') AND a.revoked_at IS NULL));
GRANT SELECT (seat_id,branch_id,version,floor_name,room,grid_row,grid_col,attributes) ON seat_layout_version TO lefyi_app;

CREATE FUNCTION place_seat(scope uuid,target uuid,nonce uuid,expected integer,f text,r text,y integer,x integer,tags text[])
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE who text:=current_setting('app.principal',true); org uuid; prior public.seat_layout_version;
BEGIN
 SELECT s.organization_id INTO org FROM public.seat s JOIN public.branch_access a ON a.branch_id=s.branch_id AND a.organization_id=s.organization_id
 WHERE s.branch_id=scope AND s.id=target AND a.principal=who AND a.role='owner' AND a.revoked_at IS NULL FOR SHARE OF a;
 IF NOT FOUND THEN RETURN -1; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(scope::text,45));
 SELECT * INTO prior FROM public.seat_layout_version WHERE actor=who AND request_key=nonce;
 IF FOUND THEN
  IF prior.seat_id=target AND prior.version=expected+1 AND prior.floor_name=f AND prior.room=r AND prior.grid_row=y AND prior.grid_col=x AND prior.attributes=tags THEN RETURN prior.version; END IF;
  RETURN 0;
 END IF;
 IF expected IS DISTINCT FROM coalesce((SELECT max(version) FROM public.seat_layout_version WHERE seat_id=target),0)
 OR EXISTS(SELECT FROM (SELECT DISTINCT ON(seat_id) * FROM public.seat_layout_version WHERE branch_id=scope ORDER BY seat_id,version DESC) latest
 WHERE seat_id<>target AND lower(floor_name)=lower(f) AND lower(room)=lower(r) AND grid_row=y AND grid_col=x) THEN RETURN 0; END IF;
 INSERT INTO public.seat_layout_version(organization_id,branch_id,seat_id,actor,request_key,version,floor_name,room,grid_row,grid_col,attributes)
 VALUES(org,scope,target,who,nonce,expected+1,f,r,y,x,tags);
 RETURN expected+1;
EXCEPTION WHEN unique_violation THEN RETURN 0;
END $$;
REVOKE ALL ON FUNCTION place_seat(uuid,uuid,uuid,integer,text,text,integer,integer,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION place_seat(uuid,uuid,uuid,integer,text,text,integer,integer,text[]) TO lefyi_app;
COMMIT;
