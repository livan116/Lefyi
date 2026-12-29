CREATE TABLE student_import (
 branch_id uuid NOT NULL REFERENCES branch,
 actor text NOT NULL,
 nonce uuid NOT NULL,
 digest text NOT NULL,
 codes text[] NOT NULL CHECK(cardinality(codes) BETWEEN 1 AND 100),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(actor,nonce)
);
ALTER TABLE student_import ENABLE ROW LEVEL SECURITY;
CREATE POLICY owner_import ON student_import TO lefyi_app USING(
 actor=current_setting('app.principal',true)
 AND EXISTS(SELECT FROM branch_access a WHERE a.branch_id=student_import.branch_id AND a.role='owner')
);
GRANT SELECT,INSERT ON student_import TO lefyi_app;
