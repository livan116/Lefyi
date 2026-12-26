ALTER TABLE branch
  ADD COLUMN opens time,
  ADD COLUMN closes time,
  ADD COLUMN version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),
  ADD CONSTRAINT valid_hours CHECK (
    (opens IS NULL AND closes IS NULL) OR
    (opens IS NOT NULL AND closes IS NOT NULL AND opens <> closes
      AND opens < time '24:00' AND closes < time '24:00')
  );

CREATE TABLE hours_audit (
  request_id uuid PRIMARY KEY,
  organization_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  actor text NOT NULL,
  previous_opens time,
  previous_closes time,
  opens time NOT NULL,
  closes time NOT NULL,
  version integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id,branch_id,version),
  FOREIGN KEY (actor,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE hours_audit ENABLE ROW LEVEL SECURITY;
CREATE POLICY owner_update ON branch FOR UPDATE TO lefyi_app USING (
  EXISTS (SELECT FROM branch_access a WHERE a.branch_id=branch.id AND a.organization_id=branch.organization_id AND a.role='owner')
);
GRANT UPDATE (opens,closes) ON branch TO lefyi_app;

CREATE FUNCTION audit_hours() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF NEW.opens IS NOT DISTINCT FROM OLD.opens AND NEW.closes IS NOT DISTINCT FROM OLD.closes THEN
    RETURN NEW;
  END IF;
  NEW.updated_at := now();
  NEW.version := OLD.version + 1;
  INSERT INTO public.hours_audit(request_id,organization_id,branch_id,actor,
    previous_opens,previous_closes,opens,closes,version)
  VALUES (current_setting('app.request_id')::uuid,OLD.organization_id,OLD.id,
    current_setting('app.principal'),OLD.opens,OLD.closes,NEW.opens,NEW.closes,NEW.version);
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION audit_hours() FROM PUBLIC;
CREATE TRIGGER branch_hours BEFORE UPDATE OF opens,closes ON branch
  FOR EACH ROW EXECUTE FUNCTION audit_hours();
