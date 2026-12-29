CREATE TABLE enquiry (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 assignee text NOT NULL,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 100),
 phone text CHECK(phone ~ '^[+]91[6-9][0-9]{9}$'),
 consent boolean NOT NULL CHECK(NOT consent OR phone IS NOT NULL),
 source text NOT NULL CHECK(source IN ('walk-in','phone','referral','online')),
 plan_id uuid NOT NULL,
 start_day date NOT NULL,
 seat_label text,
 budget integer CHECK(budget BETWEEN 0 AND 99999999),
 stage text NOT NULL DEFAULT 'new' CHECK(stage IN ('new','contacted','visit','trial','completed','waiting','offered','admitted','lost')),
 follow_up date,
 reason text,
 queued_at timestamptz,
 attempts int NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 3),
 holds uuid[],
 seat_id uuid,
 expires_at timestamptz,
 student_id uuid UNIQUE,
 membership_id uuid UNIQUE,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 version integer NOT NULL DEFAULT 1,
 FOREIGN KEY(assignee,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(organization_id,branch_id,plan_id) REFERENCES shift_plan(organization_id,branch_id,id),
 FOREIGN KEY(organization_id,branch_id,seat_id) REFERENCES seat(organization_id,branch_id,id),
 FOREIGN KEY(organization_id,branch_id,membership_id,student_id) REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 CHECK((stage='admitted')=(membership_id IS NOT NULL AND student_id IS NOT NULL)),
 CHECK(stage<>'offered' OR (cardinality(holds)>0 AND holds IS NOT NULL AND expires_at IS NOT NULL AND seat_id IS NOT NULL)),
 CHECK(stage<>'waiting' OR queued_at IS NOT NULL),
 CHECK(stage<>'lost' OR reason IS NOT NULL),
 UNIQUE(branch_id,id)
);
CREATE UNIQUE INDEX active_enquiry_phone ON enquiry(branch_id,phone) WHERE stage NOT IN ('lost','admitted');
CREATE INDEX enquiry_queue ON enquiry(branch_id,stage,queued_at,id);
CREATE INDEX enquiry_followup ON enquiry(branch_id,follow_up,id);
CREATE TABLE enquiry_activity (
 actor text NOT NULL,
 nonce uuid NOT NULL,
 digest text NOT NULL,
 branch_id uuid NOT NULL,
 enquiry_id uuid NOT NULL,
 version integer NOT NULL,
 stage text NOT NULL,
 follow_up date,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(actor,nonce),
 UNIQUE(enquiry_id,version),
 FOREIGN KEY(branch_id,enquiry_id) REFERENCES enquiry(branch_id,id)
);
ALTER TABLE enquiry ENABLE ROW LEVEL SECURITY;
ALTER TABLE enquiry_activity ENABLE ROW LEVEL SECURITY;
CREATE POLICY branch_enquiry ON enquiry TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=enquiry.branch_id AND a.role IN ('owner','manager','staff'))
);
CREATE POLICY read_enquiry_activity ON enquiry_activity FOR SELECT TO lefyi_app USING (
 EXISTS(SELECT FROM enquiry e WHERE e.id=enquiry_id)
);
CREATE POLICY log_enquiry_activity ON enquiry_activity FOR INSERT TO lefyi_app WITH CHECK (
 actor=current_setting('app.principal',true) AND EXISTS(SELECT FROM enquiry e WHERE e.id=enquiry_id)
);
GRANT SELECT,INSERT ON enquiry,enquiry_activity TO lefyi_app;
GRANT UPDATE(stage,follow_up,version,queued_at,attempts,reason,holds,seat_id,expires_at,student_id,membership_id,consent) ON enquiry TO lefyi_app;
