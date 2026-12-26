INSERT INTO organization(name) VALUES ('Banyan Study Hall'),('Lotus Reading Room');
INSERT INTO branch(organization_id,name)
SELECT id, 'Central' FROM organization
UNION ALL SELECT id, 'Lakeside' FROM organization WHERE name='Banyan Study Hall';
INSERT INTO branch_access(principal,organization_id,branch_id,role)
SELECT 'demo:' || actor, organization_id,b.id,actor
FROM branch b JOIN organization o ON o.id=b.organization_id
CROSS JOIN (VALUES ('owner'),('staff'),('student')) users(actor)
WHERE o.name='Banyan Study Hall' AND (actor='owner' OR b.name='Central')
   OR actor='student' AND o.name='Lotus Reading Room';
