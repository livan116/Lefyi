CREATE TABLE cash_close (
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 day date NOT NULL,
 opening integer NOT NULL CHECK(opening BETWEEN 0 AND 99999999),
 counted integer NOT NULL CHECK(counted BETWEEN 0 AND 99999999),
 receipts bigint NOT NULL CHECK(receipts>=0),
 submitted_by text NOT NULL,
 submitted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 submission uuid NOT NULL UNIQUE,
 reviewed_by text,
 reviewed_at timestamptz,
 review uuid UNIQUE,
 decision text CHECK(decision IN ('accepted','investigate')),
 PRIMARY KEY(branch_id,day),
 FOREIGN KEY(submitted_by,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(reviewed_by,organization_id,branch_id) REFERENCES branch_access,
 CHECK((decision IS NULL AND reviewed_by IS NULL AND reviewed_at IS NULL AND review IS NULL)
 OR (decision IS NOT NULL AND reviewed_by IS NOT NULL AND reviewed_by<>submitted_by AND reviewed_at IS NOT NULL AND review IS NOT NULL))
);
ALTER TABLE cash_close ENABLE ROW LEVEL SECURITY;
CREATE POLICY read_close ON cash_close FOR SELECT TO lefyi_app USING (
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=cash_close.branch_id AND a.role IN ('owner','manager','staff'))
);
CREATE POLICY submit_close ON cash_close FOR INSERT TO lefyi_app WITH CHECK (
 submitted_by=current_setting('app.principal',true) AND EXISTS(
 SELECT FROM branch_access a JOIN branch b ON b.id=a.branch_id
 WHERE a.branch_id=cash_close.branch_id AND a.role IN ('manager','staff') AND a.principal=submitted_by AND a.revoked_at IS NULL
 AND day<(statement_timestamp() AT TIME ZONE b.zone)::date
 AND receipts=(SELECT coalesce(sum(c.amount),0) FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
 WHERE m.branch_id=b.id AND (c.recorded_at AT TIME ZONE b.zone)::date=cash_close.day))
);
CREATE POLICY review_close ON cash_close FOR UPDATE TO lefyi_app USING (
 decision IS NULL AND EXISTS(SELECT FROM branch_access a WHERE a.branch_id=cash_close.branch_id AND a.role='owner' AND a.revoked_at IS NULL)
) WITH CHECK(reviewed_by=current_setting('app.principal',true) AND decision IS NOT NULL);
GRANT SELECT ON cash_close TO lefyi_app;
GRANT INSERT(organization_id,branch_id,day,opening,counted,receipts,submitted_by,submission) ON cash_close TO lefyi_app;
GRANT UPDATE(reviewed_by,reviewed_at,review,decision) ON cash_close TO lefyi_app;
CREATE INDEX cash_date ON hall_cash(recorded_at);
