CREATE ROLE lefyi_app LOGIN NOSUPERUSER NOBYPASSRLS;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

CREATE TABLE organization (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE branch (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES organization,
  name text NOT NULL,
  zone text NOT NULL DEFAULT 'Asia/Kolkata',
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, id)
);
CREATE TABLE branch_access (
  principal text NOT NULL,
  organization_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  role text NOT NULL CHECK (role IN ('owner','manager','staff','student')),
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(principal, organization_id, branch_id),
  FOREIGN KEY (organization_id, branch_id) REFERENCES branch(organization_id,id)
);
CREATE TABLE preference (
  principal text PRIMARY KEY,
  organization_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (principal,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE organization ENABLE ROW LEVEL SECURITY;
ALTER TABLE branch ENABLE ROW LEVEL SECURITY;
ALTER TABLE branch_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE preference ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_access ON branch_access FOR SELECT TO lefyi_app
  USING (principal = current_setting('app.principal',true) AND revoked_at IS NULL);
CREATE POLICY authorized_org ON organization FOR SELECT TO lefyi_app
  USING (EXISTS (SELECT FROM branch_access a WHERE a.organization_id = organization.id));
CREATE POLICY authorized_branch ON branch FOR SELECT TO lefyi_app
  USING (EXISTS (SELECT FROM branch_access a WHERE a.branch_id = branch.id AND a.organization_id = branch.organization_id));
CREATE POLICY own_selection ON preference TO lefyi_app
  USING (principal = current_setting('app.principal',true))
  WITH CHECK (principal = current_setting('app.principal',true) AND EXISTS (
    SELECT FROM branch_access a WHERE a.organization_id = preference.organization_id AND a.branch_id = preference.branch_id
  ));
GRANT SELECT ON organization,branch,branch_access,preference TO lefyi_app;
GRANT INSERT,UPDATE ON preference TO lefyi_app;
