-- Run once in the SQL Editor. Governed tags belong to the account, not to a catalog.
-- If one already exists you get ALREADY_EXISTS: skip that statement.
-- If CREATE GOVERNED TAG is not available, make the same three tags under
-- Catalog > Govern > Governed Tags > Create governed tag.

CREATE GOVERNED TAG returns_sensitivity
  DESCRIPTION 'How sensitive the data is'
  VALUES ('public', 'internal', 'restricted');

CREATE GOVERNED TAG returns_pii_type
  DESCRIPTION 'What kind of personal or financial data the column holds'
  VALUES ('name', 'customer_identifier', 'pseudonym', 'financial');

CREATE GOVERNED TAG returns_layer
  DESCRIPTION 'Medallion layer of the schema'
  VALUES ('landing', 'bronze', 'silver', 'gold', 'security', 'operations');
