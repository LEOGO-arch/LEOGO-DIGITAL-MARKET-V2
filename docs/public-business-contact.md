# Public business contact integration

Admin System Settings > Business Details is the source. The public RPC projects only customer contact fields, without exposing the private table or changing write permissions. Customer pages refresh on load, page return, visibility change and every minute when visible. WhatsApp checkout continues to fetch its existing public RPC at click time. Statements and new receipt previews fetch the current contact; historical receipts remain unchanged. The old return-policy contact is substituted on display without changing published policy terms. Department aliases, payment settings, currency, timezone, tax/registration and authentication are unchanged.

Production settings already contain 0187480496 and +254187480496 (confirmed read-only before changes). Do not seed or overwrite admin-saved values during deployment.
