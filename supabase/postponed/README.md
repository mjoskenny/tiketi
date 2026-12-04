# Postponed migrations

Files in this directory are preserved historical SQL and are not discovered or
applied by the Supabase CLI as migrations. Do not move them back into
`supabase/migrations` without reviewing the project migration history and the
data effects described below.

## Duplicate-version history

`duplicate-version-history/010_remove_generated_organizer_names.sql` was a
one-off data update sharing version `010` with the canonical favorites and
notifications migration. It is preserved here to keep the active migration
versions unique.

`duplicate-version-history/022_customer_access_policies.sql` was superseded by
the later MVP RLS policy set. It shared version `022` with the canonical ticket
tier options migration.

`duplicate-version-history/023_sync_customers_from_orders.sql` was superseded by
the later customer sync trigger migration. It shared version `023` with the
canonical ticket tier purchase options migration.

## Destructive historical migrations

`destructive-history/055_purge_platform_records.sql` deletes historical platform
records. It is not safe to apply to a populated database without an explicit
data-retention and backup review.

`destructive-history/056_reset_ticket_inventory_analytics.sql` resets issued
ticket counters. It can make inventory inconsistent with existing tickets and
must not be applied to a populated database without a verified reconciliation.

Moving these files does not undo changes if a migration was already applied to
a database. Before deployment, compare local and remote migration history and
verify whether each version was applied. Do not mark versions applied or repair
migration history until the deployed schema and data effects have been checked.
