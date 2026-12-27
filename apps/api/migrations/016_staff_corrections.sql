ALTER TABLE departure_correction ADD COLUMN reason text
 CHECK (reason IN ('missed_checkout','device_offline','desk_error'));
GRANT INSERT(reason) ON departure_correction TO lefyi_app;
DROP POLICY request_departure ON departure_correction;
CREATE POLICY request_departure ON departure_correction FOR INSERT TO lefyi_app WITH CHECK(
 requested_by=current_setting('app.principal',true) AND
 EXISTS(SELECT FROM attendance_session v JOIN student_profile s ON s.id=v.student_id
 JOIN branch_access a ON a.branch_id=v.branch_id AND a.principal=requested_by
 WHERE v.id=visit_id AND a.revoked_at IS NULL AND proposed>=v.checked_in AND proposed<v.checked_out
 AND ((a.role='student' AND s.linked_principal=requested_by AND reason IS NULL)
 OR (a.role IN ('staff','manager') AND reason IS NOT NULL AND v.checked_out>v.scheduled_end)))
);
