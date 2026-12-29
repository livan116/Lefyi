CREATE TABLE queue_rule (
 branch_id uuid NOT NULL,
 organization_id uuid NOT NULL,
 version integer NOT NULL CHECK(version>0),
 actor text NOT NULL,
 nonce uuid NOT NULL,
 paused boolean NOT NULL,
 priority text NOT NULL CHECK(priority IN ('oldest','soonest')),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 100),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(branch_id,version),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access,
 UNIQUE(actor,nonce)
);
ALTER TABLE queue_rule ENABLE ROW LEVEL SECURITY;
CREATE POLICY read_queue_rule ON queue_rule FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=queue_rule.branch_id AND a.role IN ('staff','manager','owner'))
);
CREATE POLICY write_queue_rule ON queue_rule FOR INSERT TO lefyi_app WITH CHECK(
 actor=current_setting('app.principal',true) AND EXISTS(SELECT FROM branch_access a WHERE a.branch_id=queue_rule.branch_id AND a.role='owner')
);
GRANT SELECT,INSERT ON queue_rule TO lefyi_app;
