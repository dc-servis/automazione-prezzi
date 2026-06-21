-- =====================================================================
-- 04_Diagnostics_ItemMaxSalePrice.sql
-- Run each block independently to isolate why #SourcePrices is empty.
-- =====================================================================

USE [DrGiorgini_Logistica];
GO

-- ----------------------------------------------------------------
-- STEP A: Check ILE rows with Reason Code = VENDITA
--         (before the join)
-- ----------------------------------------------------------------
SELECT TOP 20
    ile.[Item No_],
    ile.[Document No_],
    ile.[Document Line No_],
    ile.[Entry Type],
    ile.[Quantity],
    ile.[Posting Date],
    ile.[Reason Code]
FROM [dbo].[NAV$ItemLedgerEntry] AS ile
WHERE ile.[Reason Code] COLLATE DATABASE_DEFAULT = 'VENDITA'
  AND ile.[Entry Type]  = 1
  AND ile.[Quantity]   <> 0
ORDER BY ile.[Posting Date] DESC;
-- Expected: rows with Entry Type=1, Reason Code=VENDITA
-- If 0 rows → the synonym or the filter is wrong
GO

-- ----------------------------------------------------------------
-- STEP B: For one of the Document No_ values returned above,
--         check whether a matching Shipment Line exists
--         Replace <DOC_NO> and <LINE_NO> with real values from Step A
-- ----------------------------------------------------------------
DECLARE @DocNo   NVARCHAR(50) = '<DOC_NO>';   -- e.g. 'MVS24000001'
DECLARE @LineNo  INT          = <LINE_NO>;    -- e.g. 10000

SELECT
    sl.[Document No_],
    sl.[Line No_],
    sl.[No_]           AS [Item No_],
    sl.[Type],
    sl.[Unit Price],
    sl.[Description]
FROM [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Line$437dbf0e-84ff-417a-965d-ed2bb9650972] AS sl
WHERE sl.[Document No_] COLLATE DATABASE_DEFAULT = @DocNo COLLATE DATABASE_DEFAULT;
-- Expected: a row with Line No_ = @LineNo, Type = 2, Unit Price > 0
-- If 0 rows → the Document No_ from ILE doesn't match the Shipment
-- If Unit Price = 0 → remove the Unit Price > 0 filter
GO

-- ----------------------------------------------------------------
-- STEP C: Full join without the Unit Price > 0 filter
--         to confirm matching works at all
-- ----------------------------------------------------------------
SELECT TOP 20
    ile.[Item No_] COLLATE DATABASE_DEFAULT  AS [Item No_],
    ile.[Document No_],
    ile.[Document Line No_],
    sl.[Line No_]                            AS [SL Line No_],
    sl.[Unit Price],
    ile.[Posting Date]
FROM [dbo].[NAV$ItemLedgerEntry]  AS ile
INNER JOIN [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Line$437dbf0e-84ff-417a-965d-ed2bb9650972] AS sl
    ON  sl.[Document No_] COLLATE DATABASE_DEFAULT = ile.[Document No_] COLLATE DATABASE_DEFAULT
    AND sl.[Line No_]                              = ile.[Document Line No_]
    AND sl.[No_]          COLLATE DATABASE_DEFAULT = ile.[Item No_]   COLLATE DATABASE_DEFAULT
    AND sl.[Type]         = 2
WHERE ile.[Reason Code] COLLATE DATABASE_DEFAULT = 'VENDITA'
  AND ile.[Entry Type]  = 1
  AND ile.[Quantity]    <> 0
ORDER BY ile.[Posting Date] DESC;
-- If rows appear but Unit Price = 0 → the SP filter AND sl.[Unit Price] > 0 must be removed
-- If 0 rows → the Document Line No_ join key is wrong (see Step D)
GO

-- ----------------------------------------------------------------
-- STEP D: Try joining WITHOUT the Line No_ constraint
--         to check if the issue is the line number mismatch
-- ----------------------------------------------------------------
SELECT TOP 20
    ile.[Item No_] COLLATE DATABASE_DEFAULT  AS [Item No_],
    ile.[Document No_],
    ile.[Document Line No_],
    sl.[Line No_]                            AS [SL Line No_],
    sl.[Unit Price],
    ile.[Posting Date]
FROM [dbo].[NAV$ItemLedgerEntry]  AS ile
INNER JOIN [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Line$437dbf0e-84ff-417a-965d-ed2bb9650972] AS sl
    ON  sl.[Document No_] COLLATE DATABASE_DEFAULT = ile.[Document No_] COLLATE DATABASE_DEFAULT
    AND sl.[No_]          COLLATE DATABASE_DEFAULT = ile.[Item No_]   COLLATE DATABASE_DEFAULT
    AND sl.[Type]         = 2
WHERE ile.[Reason Code] COLLATE DATABASE_DEFAULT = 'VENDITA'
  AND ile.[Entry Type]  = 1
  AND ile.[Quantity]    <> 0
ORDER BY ile.[Posting Date] DESC;
-- If this returns rows but Step C doesn't → remove the Line No_ join condition
GO
