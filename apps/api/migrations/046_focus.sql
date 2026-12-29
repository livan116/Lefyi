BEGIN;
CREATE TABLE focus_event(
 principal text NOT NULL, organization_id uuid NOT NULL, branch_id uuid NOT NULL,
 revision integer NOT NULL CHECK(revision>0), nonce uuid NOT NULL,
 at_time timestamptz NOT NULL DEFAULT clock_timestamp(),
 action text NOT NULL CHECK(action IN ('start','pause','resume','stop','settings')),
 subject text CHECK(length(subject) BETWEEN 1 AND 50),
 goal integer NOT NULL CHECK(goal BETWEEN 1 AND 1440), exam date,
 PRIMARY KEY(principal,branch_id,revision), UNIQUE(principal,branch_id,nonce),
 FOREIGN KEY(principal,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE focus_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY focus_private ON focus_event TO lefyi_app USING(
 principal=current_setting('app.principal',true) AND EXISTS (
 SELECT FROM branch_access a WHERE a.principal=focus_event.principal AND a.role='student'
 AND a.organization_id=focus_event.organization_id AND a.branch_id=focus_event.branch_id AND a.revoked_at IS NULL));
GRANT SELECT ON focus_event TO lefyi_app;
GRANT INSERT(principal,organization_id,branch_id,revision,nonce,action,subject,goal,exam) ON focus_event TO lefyi_app;
COMMIT;
