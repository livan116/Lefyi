CREATE TABLE drawer_entry (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 day date NOT NULL,
 category text NOT NULL CHECK(category IN ('supplies','utilities','maintenance','withdrawal')),
 amount integer NOT NULL CHECK(amount BETWEEN 1 AND 99999999),
 actor text NOT NULL,
 request_key uuid NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(actor,request_key),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access
);
CREATE INDEX drawer_day ON drawer_entry(branch_id,day);
ALTER TABLE drawer_entry ENABLE ROW LEVEL SECURITY;
CREATE POLICY drawer_read ON drawer_entry FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=drawer_entry.branch_id AND a.role IN ('owner','staff','manager') AND a.revoked_at IS NULL)
);
CREATE POLICY drawer_add ON drawer_entry FOR INSERT TO lefyi_app WITH CHECK(
 actor=current_setting('app.principal',true) AND EXISTS(SELECT FROM branch_access a JOIN branch b ON b.id=a.branch_id
 WHERE a.branch_id=drawer_entry.branch_id AND a.role='owner' AND a.principal=actor AND a.revoked_at IS NULL
 AND drawer_entry.day<(statement_timestamp() AT TIME ZONE b.zone)::date)
 AND NOT EXISTS(SELECT FROM cash_close c WHERE c.branch_id=drawer_entry.branch_id AND c.day=drawer_entry.day)
);
GRANT SELECT,INSERT(organization_id,branch_id,day,category,amount,actor,request_key,request_id) ON drawer_entry TO lefyi_app;
ALTER TABLE cash_close ADD COLUMN outgoing bigint NOT NULL DEFAULT 0 CHECK(outgoing>=0);
GRANT INSERT(outgoing) ON cash_close TO lefyi_app;
CREATE POLICY drawer_total ON cash_close AS RESTRICTIVE FOR INSERT TO lefyi_app WITH CHECK(
 outgoing=(SELECT coalesce(sum(e.amount),0) FROM drawer_entry e WHERE e.branch_id=cash_close.branch_id AND e.day=cash_close.day)
);
