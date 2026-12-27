CREATE TABLE branch_closure (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 closed_on date NOT NULL,
 actor text NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 created_at timestamptz NOT NULL DEFAULT now(),
 removed_at timestamptz,
 removed_by text,
 removal_request uuid UNIQUE,
 CHECK ((removed_at IS NULL AND removed_by IS NULL AND removal_request IS NULL)
 OR (removed_at IS NOT NULL AND removed_by IS NOT NULL AND removal_request IS NOT NULL)),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(removed_by,organization_id,branch_id) REFERENCES branch_access
);
CREATE UNIQUE INDEX one_closure ON branch_closure(branch_id,closed_on) WHERE removed_at IS NULL;
ALTER TABLE branch_closure ENABLE ROW LEVEL SECURITY;
CREATE POLICY view_closures ON branch_closure FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=branch_closure.branch_id)
);
CREATE POLICY create_closure ON branch_closure FOR INSERT TO lefyi_app WITH CHECK(
 actor=current_setting('app.principal',true) AND
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=branch_closure.branch_id AND a.role='owner')
);
CREATE POLICY reopen ON branch_closure FOR UPDATE TO lefyi_app USING(
 removed_at IS NULL AND EXISTS(SELECT FROM branch_access a WHERE a.branch_id=branch_closure.branch_id AND a.role='owner')
) WITH CHECK(removed_by=current_setting('app.principal',true) AND removed_at IS NOT NULL);
GRANT SELECT ON branch_closure TO lefyi_app;
GRANT INSERT(organization_id,branch_id,closed_on,actor,request_id) ON branch_closure TO lefyi_app;
GRANT UPDATE(removed_at,removed_by,removal_request) ON branch_closure TO lefyi_app;
