CREATE TABLE branch_setup (
  actor text NOT NULL,
  request_key uuid NOT NULL,
  request_id uuid NOT NULL UNIQUE,
  organization_id uuid NOT NULL,
  branch_id uuid NOT NULL UNIQUE,
  name text NOT NULL,
  opens time NOT NULL,
  closes time NOT NULL,
  seat_count integer NOT NULL CHECK (seat_count BETWEEN 0 AND 100),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(actor,request_key),
  FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE branch_setup ENABLE ROW LEVEL SECURITY;
CREATE UNIQUE INDEX branch_name_per_org ON branch(organization_id,lower(btrim(name)));

-- The application cannot directly insert grants. Only this limited operation
-- may issue an owner grant, always to the owner who made the request.
CREATE FUNCTION setup_branch(org uuid, label text, start_at time, end_at time,
  seats integer, nonce uuid, request uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  caller text := current_setting('app.principal',true);
  saved public.branch_setup%ROWTYPE;
  fresh uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('setup:'||caller,0));
  PERFORM 1 FROM public.branch_access
    WHERE principal=caller AND organization_id=org AND role='owner' AND revoked_at IS NULL
    ORDER BY branch_id LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN RETURN 'denied'; END IF;
  SELECT * INTO saved FROM public.branch_setup WHERE actor=caller AND request_key=nonce;
  IF FOUND THEN
    IF saved.organization_id<>org OR saved.name<>label OR saved.opens<>start_at
       OR saved.closes<>end_at OR saved.seat_count<>seats THEN RETURN 'conflict'; END IF;
    PERFORM 1 FROM public.branch_access WHERE principal=caller AND branch_id=saved.branch_id
      AND role='owner' AND revoked_at IS NULL FOR SHARE;
    IF NOT FOUND THEN RETURN 'denied'; END IF;
    RETURN saved.branch_id::text;
  END IF;
  IF (SELECT count(*) FROM public.branch_access WHERE principal=caller AND revoked_at IS NULL)>=100
    THEN RETURN 'conflict'; END IF;
  INSERT INTO public.branch(organization_id,name,opens,closes)
    VALUES(org,label,start_at,end_at) ON CONFLICT DO NOTHING RETURNING id INTO fresh;
  IF fresh IS NULL THEN RETURN 'conflict'; END IF;
  INSERT INTO public.branch_access(principal,organization_id,branch_id,role)
    VALUES(caller,org,fresh,'owner');
  INSERT INTO public.seat(organization_id,branch_id,label,created_by)
    SELECT org,fresh,'A-'||lpad(n::text,3,'0'),caller FROM generate_series(1,seats) n;
  INSERT INTO public.branch_setup(actor,request_key,request_id,organization_id,branch_id,name,opens,closes,seat_count)
    VALUES(caller,nonce,request,org,fresh,label,start_at,end_at,seats);
  RETURN fresh::text;
END $$;
REVOKE ALL ON FUNCTION setup_branch(uuid,text,time,time,integer,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION setup_branch(uuid,text,time,time,integer,uuid,uuid) TO lefyi_app;
