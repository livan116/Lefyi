ALTER TABLE attendance_session ADD UNIQUE (organization_id,branch_id,student_id,id);
CREATE TABLE departure_correction (
 visit_id uuid PRIMARY KEY,
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 proposed timestamptz NOT NULL,
 requested_by text NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 created_at timestamptz NOT NULL DEFAULT now(),
 decision text CHECK(decision IN ('approved','rejected')),
 decided_by text,
 decision_request uuid UNIQUE,
 decided_at timestamptz,
 CHECK ((decision IS NULL AND decided_by IS NULL AND decision_request IS NULL AND decided_at IS NULL)
 OR (decision IS NOT NULL AND decided_by IS NOT NULL AND decision_request IS NOT NULL AND decided_at IS NOT NULL AND decided_by<>requested_by)),
 FOREIGN KEY(organization_id,branch_id,student_id,visit_id) REFERENCES attendance_session(organization_id,branch_id,student_id,id),
 FOREIGN KEY(requested_by,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(decided_by,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE departure_correction ENABLE ROW LEVEL SECURITY;
CREATE POLICY view_departure ON departure_correction FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM attendance_session v WHERE v.id=visit_id)
);
CREATE POLICY request_departure ON departure_correction FOR INSERT TO lefyi_app WITH CHECK(
 requested_by=current_setting('app.principal',true) AND
 EXISTS(SELECT FROM attendance_session v JOIN student_profile s ON s.id=v.student_id
 JOIN branch_access a ON a.branch_id=v.branch_id AND a.principal=s.linked_principal
 WHERE v.id=visit_id AND a.role='student' AND proposed>=v.checked_in AND proposed<v.checked_out)
);
CREATE POLICY decide_departure ON departure_correction FOR UPDATE TO lefyi_app USING(
 decision IS NULL AND EXISTS(SELECT FROM branch_access a WHERE a.branch_id=departure_correction.branch_id AND a.role='owner')
) WITH CHECK(decided_by=current_setting('app.principal',true) AND decision IS NOT NULL);
GRANT SELECT ON departure_correction TO lefyi_app;
GRANT INSERT(visit_id,organization_id,branch_id,student_id,proposed,requested_by,request_id) ON departure_correction TO lefyi_app;
GRANT UPDATE(decision,decided_by,decision_request,decided_at) ON departure_correction TO lefyi_app;
