-- Use the existing branch/date index. invoice_reader still enforces membership
-- visibility and the composite foreign key binds the receipt to its branch.
GRANT SELECT(branch_id) ON hall_cash TO lefyi_app;
