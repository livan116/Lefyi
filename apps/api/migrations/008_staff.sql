-- Sandbox identities stand in for verified provider subjects. No address lookup
-- or role supplied by the client can change the recipient of an invitation.
CREATE TABLE staff_invitation (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  recipient text NOT NULL,
  issuer text NOT NULL,
  request_key uuid NOT NULL,
  issued_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT now()+interval '24 hours',
  accepted_at timestamptz,
  ended_at timestamptz,
  UNIQUE (issuer,request_key),
  FOREIGN KEY (issuer,organization_id,branch_id) REFERENCES branch_access,
  CHECK (issuer<>recipient),
  CHECK (accepted_at IS NULL OR accepted_at<expires_at)
);
CREATE UNIQUE INDEX staff_one_open ON staff_invitation(branch_id,recipient) WHERE ended_at IS NULL;
CREATE INDEX staff_inbox ON staff_invitation(recipient,expires_at) WHERE ended_at IS NULL AND accepted_at IS NULL;
CREATE TABLE staff_event (
  request_id uuid PRIMARY KEY,
  invitation_id uuid NOT NULL REFERENCES staff_invitation,
  actor text NOT NULL,
  action text NOT NULL CHECK(action IN ('invite','accept','decline','cancel','revoke')),
  occurred_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE staff_invitation ENABLE ROW LEVEL SECURITY;
ALTER TABLE staff_event ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION staff_list(scope uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,pg_temp AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'branchId',b.id,
    'branch',b.name,'organization',o.name,'active',i.accepted_at IS NOT NULL,
    'expires',i.expires_at) ORDER BY i.issued_at DESC),'[]'::jsonb)
  FROM public.staff_invitation i JOIN public.branch b ON (b.organization_id,b.id)=(i.organization_id,i.branch_id)
  JOIN public.organization o ON o.id=i.organization_id
  JOIN public.branch_access a ON (a.organization_id,a.branch_id,a.principal)=(i.organization_id,i.branch_id,i.issuer)
  WHERE i.ended_at IS NULL AND
  ((scope IS NULL AND i.recipient=current_setting('app.principal',true) AND i.accepted_at IS NULL
    AND a.role='owner' AND a.revoked_at IS NULL AND i.expires_at>now())
  OR (i.branch_id=scope AND (i.accepted_at IS NOT NULL OR i.expires_at>now()) AND EXISTS
    (SELECT FROM public.branch_access g WHERE g.branch_id=scope AND g.role='owner' AND g.revoked_at IS NULL
     AND g.principal=current_setting('app.principal',true))))
$$;

CREATE FUNCTION staff_change(operation text, target uuid, nonce uuid, request uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
  caller text:=current_setting('app.principal',true);
  item public.staff_invitation%ROWTYPE;
  org uuid;
  recipient_id constant text:='demo:recruit';
BEGIN
  IF caller IS NULL OR caller='' THEN RETURN 'denied'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('staff:'||recipient_id,0));
  IF operation='invite' THEN
    SELECT organization_id INTO org FROM public.branch_access WHERE branch_id=target
      AND principal=caller AND role='owner' AND revoked_at IS NULL FOR SHARE;
    IF NOT FOUND THEN RETURN 'denied'; END IF;
    SELECT * INTO item FROM public.staff_invitation WHERE issuer=caller AND request_key=nonce;
    IF FOUND THEN
      IF item.branch_id<>target THEN RETURN 'conflict'; END IF;
      RETURN item.id::text;
    END IF;
    UPDATE public.staff_invitation SET ended_at=expires_at WHERE recipient=recipient_id
      AND branch_id=target AND accepted_at IS NULL AND ended_at IS NULL AND expires_at<=clock_timestamp();
    IF EXISTS(SELECT FROM public.branch_access WHERE branch_id=target AND principal=recipient_id
      AND (revoked_at IS NULL OR role<>'staff')) THEN RETURN 'conflict'; END IF;
    INSERT INTO public.staff_invitation(organization_id,branch_id,recipient,issuer,request_key)
      VALUES(org,target,recipient_id,caller,nonce) ON CONFLICT DO NOTHING RETURNING * INTO item;
    IF NOT FOUND THEN RETURN 'conflict'; END IF;
  ELSE
    SELECT * INTO item FROM public.staff_invitation WHERE id=target FOR UPDATE;
    IF NOT FOUND THEN RETURN 'denied'; END IF;
    IF operation IN ('accept','decline') THEN
      IF caller<>item.recipient THEN RETURN 'denied'; END IF;
      PERFORM 1 FROM public.branch_access WHERE branch_id=item.branch_id AND principal=item.issuer
        AND role='owner' AND revoked_at IS NULL FOR SHARE;
      IF NOT FOUND THEN RETURN 'denied'; END IF;
    ELSIF operation IN ('cancel','revoke') THEN
      PERFORM 1 FROM public.branch_access WHERE branch_id=item.branch_id AND principal=caller
        AND role='owner' AND revoked_at IS NULL FOR SHARE;
      IF NOT FOUND THEN RETURN 'denied'; END IF;
    ELSE RETURN 'denied';
    END IF;
    IF item.ended_at IS NOT NULL THEN RETURN 'conflict'; END IF;
    IF operation='revoke' THEN
      IF item.accepted_at IS NULL THEN RETURN 'conflict'; END IF;
      UPDATE public.branch_access SET revoked_at=clock_timestamp()
        WHERE branch_id=item.branch_id AND principal=item.recipient AND role='staff' AND revoked_at IS NULL;
      IF NOT FOUND THEN RETURN 'conflict'; END IF;
    ELSIF item.accepted_at IS NOT NULL OR item.expires_at<=clock_timestamp() THEN RETURN 'conflict';
    END IF;
    IF operation='accept' THEN
      IF (SELECT count(*) FROM public.branch_access WHERE principal=caller AND revoked_at IS NULL)>=100
        THEN RETURN 'conflict'; END IF;
      INSERT INTO public.branch_access AS g(principal,organization_id,branch_id,role)
        VALUES(caller,item.organization_id,item.branch_id,'staff')
        ON CONFLICT(principal,organization_id,branch_id) DO UPDATE SET revoked_at=NULL
        WHERE g.role='staff' AND g.revoked_at IS NOT NULL;
      IF NOT FOUND THEN RETURN 'conflict'; END IF;
      UPDATE public.staff_invitation SET accepted_at=clock_timestamp() WHERE id=target;
    ELSE
      UPDATE public.staff_invitation SET ended_at=clock_timestamp() WHERE id=target;
    END IF;
  END IF;
  INSERT INTO public.staff_event(request_id,invitation_id,actor,action) VALUES(request,item.id,caller,operation);
  RETURN item.id::text;
END $$;
REVOKE ALL ON FUNCTION staff_change(text,uuid,uuid,uuid),staff_list(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION staff_change(text,uuid,uuid,uuid),staff_list(uuid) TO lefyi_app;
