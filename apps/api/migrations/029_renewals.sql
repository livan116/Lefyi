ALTER TABLE fixed_membership
 ADD COLUMN renews uuid UNIQUE,
 ADD FOREIGN KEY(organization_id,branch_id,renews,student_id)
 REFERENCES fixed_membership(organization_id,branch_id,id,student_id);

-- Use the same lock as collections so a concurrent refund cannot slip between
-- the balance check and the grant. All sessions are inserted in this transaction.
CREATE FUNCTION check_renewal() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
 SET search_path=pg_catalog,pg_temp AS $$
DECLARE original public.fixed_membership%ROWTYPE;
BEGIN
 SELECT * INTO original FROM public.fixed_membership m
 WHERE m.id=NEW.renews AND m.organization_id=NEW.organization_id
 AND m.branch_id=NEW.branch_id AND m.student_id=NEW.student_id
 AND m.seat_id IS NOT DISTINCT FROM NEW.seat_id
 AND m.plan_version=NEW.plan_version AND m.price_paise=NEW.price_paise
 AND m.opens=NEW.opens AND m.closes=NEW.closes
 AND m.end_exclusive=NEW.first_day AND m.end_exclusive-m.first_day=NEW.end_exclusive-NEW.first_day
 FOR UPDATE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF original.price_paise<>(SELECT coalesce(sum(amount),0) FROM public.hall_cash WHERE membership_id=original.id)
 THEN RETURN NULL; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION check_renewal() FROM PUBLIC;
CREATE TRIGGER renewal_terms BEFORE INSERT ON fixed_membership FOR EACH ROW
 WHEN (NEW.renews IS NOT NULL) EXECUTE FUNCTION check_renewal();
