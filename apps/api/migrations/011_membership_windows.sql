-- The calendar-date constraint prevents duplicate service days. Adjacent
-- dates also need a time check when a student switches overnight shifts.
ALTER TABLE fixed_membership ADD CONSTRAINT student_session_window
 EXCLUDE USING gist (
 student_id WITH =,
 tsrange(first_day+opens,end_exclusive-1+(closes<opens)::int+closes,'[)') WITH &&
 );
