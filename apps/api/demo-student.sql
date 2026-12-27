SELECT set_config('app.principal','demo:owner',true),set_config('app.request_id',gen_random_uuid()::text,true);
INSERT INTO student_profile(organization_id,branch_id,code,name,linked_principal,created_by,request_key)
SELECT organization_id,branch_id,'DEMO-001','Demo Student','demo:student','demo:owner',gen_random_uuid()
FROM branch_access a WHERE principal='demo:owner' AND EXISTS (
 SELECT FROM branch_access s WHERE s.principal='demo:student' AND s.branch_id=a.branch_id
);
