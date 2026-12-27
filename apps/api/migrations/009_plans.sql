CREATE TABLE shift_plan (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 60),
 opens time NOT NULL,
 closes time NOT NULL CHECK(closes<>opens AND closes<time '24:00' AND opens<time '24:00'),
 days integer NOT NULL CHECK(days BETWEEN 1 AND 365),
 branch_version integer NOT NULL,
 actor text NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 request_key uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access,
 UNIQUE(organization_id,branch_id,id),
 UNIQUE(actor,request_key)
);
CREATE UNIQUE INDEX shift_name ON shift_plan(branch_id,branch_version,lower(name));
ALTER TABLE shift_plan ENABLE ROW LEVEL SECURITY;
CREATE POLICY read_plans ON shift_plan FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=shift_plan.branch_id AND a.role IN ('owner','manager','staff'))
);
CREATE POLICY create_plan ON shift_plan FOR INSERT TO lefyi_app WITH CHECK(
 actor=current_setting('app.principal',true) AND EXISTS(SELECT FROM branch_access a JOIN branch b ON b.id=a.branch_id
 WHERE a.branch_id=shift_plan.branch_id AND a.role='owner' AND b.version=shift_plan.branch_version)
);
GRANT SELECT,INSERT ON shift_plan TO lefyi_app;

ALTER TABLE fixed_membership
 DROP CONSTRAINT fixed_membership_plan_version_check,
 DROP CONSTRAINT fixed_membership_check,
 ADD COLUMN plan_id uuid,
 ADD COLUMN plan_name text NOT NULL DEFAULT 'Pilot week',
 ADD FOREIGN KEY(organization_id,branch_id,plan_id) REFERENCES shift_plan(organization_id,branch_id,id),
 ADD CHECK(end_exclusive-first_day BETWEEN 1 AND 365),
 ADD CHECK((plan_id IS NULL AND plan_version='pilot-week-v1' AND end_exclusive=first_day+7)
  OR (plan_id IS NOT NULL AND plan_version=plan_id::text));
