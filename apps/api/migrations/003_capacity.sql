CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE TABLE seat (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 label text NOT NULL CHECK (label ~ '^[A-Z0-9][A-Z0-9-]{0,15}$'),
 created_by text NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (organization_id,branch_id,id),
 UNIQUE (organization_id,branch_id,label),
 FOREIGN KEY (created_by,organization_id,branch_id) REFERENCES branch_access
);
CREATE TABLE reservation (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 seat_id uuid NOT NULL,
 actor text NOT NULL,
 request_key uuid NOT NULL,
 starts timestamptz NOT NULL,
 ends timestamptz NOT NULL CHECK (ends>starts),
 status text NOT NULL DEFAULT 'hold' CHECK (status IN ('hold','expired','released','reserved','blocked')),
 expires_at timestamptz NOT NULL DEFAULT (clock_timestamp()+interval '10 minutes'),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY (organization_id,branch_id,seat_id) REFERENCES seat(organization_id,branch_id,id),
 FOREIGN KEY (actor,organization_id,branch_id) REFERENCES branch_access,
 UNIQUE (organization_id,branch_id,actor,request_key),
 EXCLUDE USING gist (seat_id WITH =,tstzrange(starts,ends,'[)') WITH &&)
   WHERE (status IN ('hold','reserved','blocked'))
);
CREATE INDEX active_holds ON reservation(organization_id,branch_id,expires_at) WHERE status='hold';
ALTER TABLE seat ENABLE ROW LEVEL SECURITY;
ALTER TABLE reservation ENABLE ROW LEVEL SECURITY;
CREATE POLICY read_seat ON seat FOR SELECT TO lefyi_app USING (
 EXISTS (SELECT FROM branch_access a WHERE a.branch_id=seat.branch_id AND a.organization_id=seat.organization_id AND a.role IN ('owner','staff','manager')));
CREATE POLICY add_seat ON seat FOR INSERT TO lefyi_app WITH CHECK (
 EXISTS (SELECT FROM branch_access a WHERE a.branch_id=seat.branch_id AND a.organization_id=seat.organization_id AND a.role='owner' AND a.principal=created_by));
CREATE POLICY read_capacity ON reservation FOR SELECT TO lefyi_app USING (
 EXISTS (SELECT FROM seat s WHERE s.id=reservation.seat_id AND s.branch_id=reservation.branch_id AND s.organization_id=reservation.organization_id));
CREATE POLICY hold_capacity ON reservation FOR INSERT TO lefyi_app WITH CHECK (
 actor=current_setting('app.principal',true) AND status='hold' AND EXISTS (SELECT FROM seat s WHERE s.id=reservation.seat_id));
CREATE POLICY expire_capacity ON reservation FOR UPDATE TO lefyi_app USING (
 status='hold' AND expires_at<=clock_timestamp() AND EXISTS (SELECT FROM seat s WHERE s.id=reservation.seat_id))
 WITH CHECK (status='expired');
GRANT SELECT ON seat,reservation TO lefyi_app;
GRANT INSERT (organization_id,branch_id,label,created_by) ON seat TO lefyi_app;
GRANT INSERT (organization_id,branch_id,actor,request_key,seat_id,starts,ends) ON reservation TO lefyi_app;
GRANT UPDATE (status,updated_at) ON reservation TO lefyi_app;
