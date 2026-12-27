CREATE TABLE student_profile (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 code text NOT NULL CHECK(code ~ '^[A-Z0-9][A-Z0-9-]{0,19}$'),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 100),
 phone text CHECK(phone ~ '^[+]91[6-9][0-9]{9}$'),
 linked_principal text,
 archived boolean NOT NULL DEFAULT false,
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 created_by text NOT NULL,
 request_key uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(organization_id,branch_id,id),
 UNIQUE(organization_id,branch_id,code),
 UNIQUE(organization_id,branch_id,linked_principal),
 UNIQUE(organization_id,branch_id,created_by,request_key),
 FOREIGN KEY(created_by,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(linked_principal,organization_id,branch_id) REFERENCES branch_access
);
CREATE INDEX student_directory ON student_profile(organization_id,branch_id,archived,code);
ALTER TABLE student_profile ENABLE ROW LEVEL SECURITY;
CREATE POLICY manage_students ON student_profile TO lefyi_app USING (
 EXISTS (SELECT FROM branch_access a WHERE a.organization_id=student_profile.organization_id
 AND a.branch_id=student_profile.branch_id AND a.role IN ('owner','manager','staff'))
);
CREATE POLICY own_profile ON student_profile FOR SELECT TO lefyi_app USING (
 linked_principal=current_setting('app.principal',true)
 AND EXISTS (SELECT FROM branch_access a WHERE a.organization_id=student_profile.organization_id
 AND a.branch_id=student_profile.branch_id AND a.role='student')
);
GRANT SELECT ON student_profile TO lefyi_app;
GRANT INSERT(organization_id,branch_id,code,name,phone,created_by,request_key) ON student_profile TO lefyi_app;
GRANT UPDATE(name,phone,archived) ON student_profile TO lefyi_app;

CREATE TABLE student_audit (
 request_id uuid PRIMARY KEY,
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 actor text NOT NULL,
 action text NOT NULL CHECK(action IN ('created','updated','archived','restored')),
 version integer NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(organization_id,branch_id,student_id) REFERENCES student_profile(organization_id,branch_id,id) DEFERRABLE INITIALLY DEFERRED,
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access,
 UNIQUE(student_id,version)
);
ALTER TABLE student_audit ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION student_version() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 NEW.version := OLD.version+1;
 NEW.updated_at := clock_timestamp();
 RETURN NEW;
END $$;
CREATE TRIGGER version_student BEFORE UPDATE ON student_profile FOR EACH ROW EXECUTE FUNCTION student_version();

CREATE FUNCTION record_student_change() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 actor_id text := current_setting('app.principal');
BEGIN
 IF TG_OP='INSERT' AND NEW.created_by IS DISTINCT FROM actor_id THEN
   RAISE EXCEPTION 'Invalid creator';
 END IF;
 INSERT INTO public.student_audit(request_id,organization_id,branch_id,student_id,actor,action,version)
 VALUES (current_setting('app.request_id')::uuid,NEW.organization_id,NEW.branch_id,NEW.id,actor_id,
 CASE WHEN TG_OP='INSERT' THEN 'created'
 WHEN NEW.archived AND NOT OLD.archived THEN 'archived'
 WHEN OLD.archived AND NOT NEW.archived THEN 'restored'
 ELSE 'updated' END, NEW.version);
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION record_student_change() FROM PUBLIC;
CREATE TRIGGER audit_student AFTER INSERT OR UPDATE ON student_profile FOR EACH ROW EXECUTE FUNCTION record_student_change();
