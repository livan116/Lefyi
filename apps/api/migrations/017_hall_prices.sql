ALTER TABLE shift_plan
 ADD COLUMN price_paise integer NOT NULL DEFAULT 0 CHECK (price_paise BETWEEN 0 AND 99999999),
 ADD UNIQUE (organization_id,branch_id,id,price_paise);

-- A paid plan creates a single immutable invoice line on its admission.
-- The sandbox uses a globally unique number and does not calculate tax.
ALTER TABLE fixed_membership
 DROP CONSTRAINT fixed_membership_price_paise_check,
 ADD CHECK (price_paise BETWEEN 0 AND 99999999 AND (plan_id IS NOT NULL OR price_paise=0)),
 ADD FOREIGN KEY (organization_id,branch_id,plan_id,price_paise)
 REFERENCES shift_plan(organization_id,branch_id,id,price_paise),
 ADD COLUMN currency text NOT NULL DEFAULT 'INR' CHECK(currency='INR'),
 ADD COLUMN discount_paise integer NOT NULL DEFAULT 0 CHECK(discount_paise=0),
 ADD COLUMN tax_paise integer NOT NULL DEFAULT 0 CHECK(tax_paise=0),
 ADD COLUMN invoice_number text GENERATED ALWAYS AS
  (CASE WHEN price_paise>0 THEN 'H-' || id::text END) STORED UNIQUE;
