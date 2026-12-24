-- Vincent approved deployment with all new loans paused.
-- Preserve individual product settings, historical offers, loans and repayments.
-- The Super Admin can deliberately choose testing or legally verified live mode later.
update private.loan_launch_control set mode='closed'
where id=1 and mode='testing' and verified_at is null;
