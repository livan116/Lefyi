CREATE TABLE service_ticket (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 reporter text NOT NULL,
 category text NOT NULL CHECK(category IN ('ac','wifi','noise','charging','water','washroom','furniture','other')),
 detail text NOT NULL CHECK(length(btrim(detail)) BETWEEN 3 AND 500),
 status text NOT NULL DEFAULT 'open' CHECK(status IN ('open','assigned','resolved','closed')),
 assignee text,
 resolution text CHECK(length(btrim(resolution)) BETWEEN 3 AND 500),
 version integer NOT NULL DEFAULT 1,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((status='open')=(assignee IS NULL)),
 CHECK ((status IN ('resolved','closed'))=(resolution IS NOT NULL)),
 FOREIGN KEY(organization_id,branch_id,student_id) REFERENCES student_profile(organization_id,branch_id,id),
 FOREIGN KEY(reporter,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(assignee,organization_id,branch_id) REFERENCES branch_access
);
CREATE INDEX service_queue ON service_ticket(branch_id,created_at,id);
CREATE INDEX my_tickets ON service_ticket(branch_id,reporter,created_at,id);
CREATE TABLE ticket_activity (
 ticket_id uuid NOT NULL REFERENCES service_ticket,
 version integer NOT NULL,
 actor text NOT NULL,
 nonce uuid NOT NULL,
 action text NOT NULL,
 note text,
 happened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(ticket_id,version),
 UNIQUE(actor,nonce)
);
ALTER TABLE service_ticket ENABLE ROW LEVEL SECURITY;
ALTER TABLE ticket_activity ENABLE ROW LEVEL SECURITY;
CREATE POLICY ticket_reader ON service_ticket FOR SELECT TO lefyi_app USING (
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=service_ticket.branch_id
 AND a.principal=current_setting('app.principal',true) AND a.revoked_at IS NULL AND
 (a.role IN ('owner','manager','staff') OR
 (a.role='student' AND a.principal=reporter AND EXISTS (
   SELECT FROM student_profile p WHERE p.id=student_id AND p.branch_id=service_ticket.branch_id
   AND NOT p.archived AND p.linked_principal=reporter))))
);
GRANT SELECT ON service_ticket TO lefyi_app;
-- Activity is private audit history. State changes and audit writes commit together.
CREATE FUNCTION change_ticket(scope uuid,target uuid,nonce_key uuid,operation text,expected integer,kind text,message text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 access public.branch_access%ROWTYPE;
 profile uuid;
 item public.service_ticket%ROWTYPE;
 previous public.ticket_activity%ROWTYPE;
BEGIN
 SELECT * INTO access FROM public.branch_access WHERE principal=caller AND branch_id=scope AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND OR access.role NOT IN ('owner','manager','staff','student') THEN RETURN NULL; END IF;
 IF access.role='student' THEN
   SELECT id INTO profile FROM public.student_profile WHERE branch_id=scope AND linked_principal=caller AND NOT archived FOR SHARE;
   IF NOT FOUND OR operation NOT IN ('create','confirm','reopen') THEN RETURN NULL; END IF;
 ELSIF operation NOT IN ('claim','release','resolve') THEN RETURN NULL; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(nonce_key::text,34));
 SELECT * INTO previous FROM public.ticket_activity WHERE actor=caller AND nonce=nonce_key;
 IF FOUND THEN
   SELECT * INTO item FROM public.service_ticket WHERE id=previous.ticket_id AND branch_id=scope;
   IF NOT FOUND OR previous.action<>operation OR previous.version<>expected+1 OR
    (access.role='student' AND item.student_id<>profile) THEN RETURN NULL; END IF;
   IF operation='create' AND target IS NULL AND item.category=kind AND item.detail=message THEN RETURN item.id; END IF;
   IF operation<>'create' AND target=item.id AND previous.note IS NOT DISTINCT FROM message THEN RETURN item.id; END IF;
   RETURN NULL;
 END IF;
 IF operation='create' AND target IS NULL AND expected=0 THEN
   INSERT INTO public.service_ticket(organization_id,branch_id,student_id,reporter,category,detail)
   VALUES(access.organization_id,scope,profile,caller,kind,message) RETURNING * INTO item;
 ELSE
   SELECT * INTO item FROM public.service_ticket WHERE branch_id=scope AND id=target FOR UPDATE;
   IF NOT FOUND OR item.version IS DISTINCT FROM expected THEN RETURN NULL; END IF;
   IF operation='claim' AND item.status='open' THEN
     item.assignee:=caller; item.status:='assigned';
   ELSIF operation='release' AND item.status='assigned' AND (item.assignee=caller OR access.role IN ('owner','manager')) THEN
     item.assignee:=NULL; item.status:='open';
   ELSIF operation='resolve' AND item.status='assigned' AND item.assignee=caller AND message IS NOT NULL THEN
     item.resolution:=message; item.status:='resolved';
   ELSIF operation IN ('confirm','reopen') AND item.status='resolved' AND item.reporter=caller AND item.student_id=profile THEN
     IF operation='confirm' THEN item.status:='closed';
     ELSE item.status:='open'; item.assignee:=NULL; item.resolution:=NULL; END IF;
   ELSE RETURN NULL; END IF;
   UPDATE public.service_ticket SET status=item.status,assignee=item.assignee,resolution=item.resolution,
   version=version+1,updated_at=clock_timestamp() WHERE id=target RETURNING * INTO item;
 END IF;
 INSERT INTO public.ticket_activity(ticket_id,version,actor,nonce,action,note)
 VALUES(item.id,item.version,caller,nonce_key,operation,CASE WHEN operation='resolve' THEN message END);
 RETURN item.id;
END $$;
REVOKE ALL ON FUNCTION change_ticket(uuid,uuid,uuid,text,integer,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION change_ticket(uuid,uuid,uuid,text,integer,text,text) TO lefyi_app;
