-- Gate test: ops_reconciliation_summary must show PASS.
-- Blocks the build if row/revenue counts drift between raw and marts.
-- This mirrors the manual check in the production approval gate.

select recon_status
from {{ ref('ops_reconciliation_summary') }}
where recon_status != 'PASS'
