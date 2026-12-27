CREATE TABLE owner_registration(
 actor text PRIMARY KEY,
 organization_id uuid NOT NULL UNIQUE,
 branch_id uuid NOT NULL UNIQUE,
 request_id uuid NOT NULL UNIQUE,
 request_key uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE owner_registration ENABLE ROW LEVEL SECURITY;
CREATE FUNCTION register_hall(hall text, site text,nonce uuid,request uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 org uuid;
 fresh uuid;
BEGIN
 IF caller IS DISTINCT FROM 'demo:founder' THEN RETURN 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('setup:'||caller,0));
 SELECT r.branch_id INTO fresh FROM public.owner_registration r
 JOIN public.organization o ON o.id=r.organization_id
 JOIN public.branch b ON b.id=r.branch_id
 JOIN public.branch_access a ON a.branch_id=r.branch_id AND a.principal=r.actor
 WHERE r.actor=caller AND r.request_key=nonce AND o.name=hall AND b.name=site
 AND a.role='owner' AND a.revoked_at IS NULL;
 IF FOUND THEN RETURN fresh::text; END IF;
 IF EXISTS(SELECT FROM public.branch_access WHERE principal=caller) THEN RETURN 'conflict'; END IF;
 INSERT INTO public.organization(name) VALUES(hall) RETURNING id INTO org;
 INSERT INTO public.branch(organization_id,name) VALUES(org,site) RETURNING id INTO fresh;
 INSERT INTO public.branch_access(principal,organization_id,branch_id,role) VALUES(caller,org,fresh,'owner');
 INSERT INTO public.owner_registration(actor,organization_id,branch_id,request_id,request_key)
 VALUES(caller,org,fresh,request,nonce);
 RETURN fresh::text;
END $$;
REVOKE ALL ON FUNCTION register_hall(text,text,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION register_hall(text,text,uuid,uuid) TO lefyi_app;
