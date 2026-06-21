-- =====================================================================
-- 02_CreateStoredProcedure_UpdateItemMaxSalePrice.sql
-- Database : DrGiorgini_Logistica (192.168.10.31)
-- Purpose  : Reads NAV Item Ledger Entries with Reason Code = 'VENDITA',
--            computes the highest unit sale price per item, and:
--              • INSERTS new items not yet in ItemMaxSalePrice
--              • UPDATES existing items only when the new price is HIGHER
--              • Logs every change to ItemMaxSalePriceHistory (audit trail)
--              • Sends an HTML email summary for every change
--
-- Mail config is copied from [dbo].[SP_Alert_InsPrebolla]:
--   profile  : 'Invio mail'
--   recipients / copy_recipients / blind_copy_recipients: adjust below as needed
--
-- ⚠️  IMPORTANT – SOURCE TABLE
--     Verify the exact 4-part linked-server path (or synonym name) for the
--     NAV Item Ledger Entry table in your environment and replace the
--     placeholder below.  Example for a linked server:
--
--       [192.168.20.100].[BC203-Prod].[dbo].[NAV$Item Ledger Entry$<GUID>]
--
--     If the table lives locally in DrGiorgini_Logistica as a synonym or
--     view, use just  [dbo].[NAV$Item Ledger Entry].
-- =====================================================================

USE [DrGiorgini_Logistica];
GO

CREATE OR ALTER PROCEDURE [dbo].[usp_UpdateItemMaxSalePrice]
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- ----------------------------------------------------------------
    -- Step 1 – Read current max unit-sale price per item
    --
    --  ILE.[Document No_] = MVS external bolla number
    --                     = H_Ext.[Nr_ Bolla Definitiva]
    --  We must bridge through the Header Extension to reach the BC
    --  Sales Shipment No_ that keys the Shipment Line — same pattern
    --  as servisOldestSaleTracking.sql.
    -- ----------------------------------------------------------------
    CREATE TABLE #SourcePrices
    (
        [Item No_]          NVARCHAR(50)   COLLATE DATABASE_DEFAULT NOT NULL,
        [Description]       NVARCHAR(100)  COLLATE DATABASE_DEFAULT NULL,
        [VRP eCode Value]   NVARCHAR(50)   COLLATE DATABASE_DEFAULT NULL,
        [CodMinisteriale]   NVARCHAR(50)   COLLATE DATABASE_DEFAULT NULL,
        [Max Sale Price]    DECIMAL(18, 4) NOT NULL,
        [Last Sale Date]    DATE           NOT NULL
    );

    INSERT INTO #SourcePrices ([Item No_], [Description], [VRP eCode Value], [CodMinisteriale], [Max Sale Price], [Last Sale Date])
    SELECT
        ile.[Item No_] COLLATE DATABASE_DEFAULT,
        MAX(itm.[Description])       COLLATE DATABASE_DEFAULT AS [Description],
        MAX(itm.[VRP eCode Value])   COLLATE DATABASE_DEFAULT AS [VRP eCode Value],
        MAX(itm.[CodMinisteriale])   COLLATE DATABASE_DEFAULT AS [CodMinisteriale],
        MAX(sl.[Unit Price])    AS [Max Sale Price],
        MAX(ile.[Posting Date]) AS [Last Sale Date]
    FROM
        [dbo].[NAV$ItemLedgerEntry] AS ile
    INNER JOIN
        -- Extension header: maps external MVS bolla No_ → BC shipment No_
        [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Header$eb03b4b9-5b68-4e34-8fdf-743c67fd707e] AS H_Ext
            ON  H_Ext.[Nr_ Bolla Definitiva] COLLATE DATABASE_DEFAULT
              = ile.[Document No_]           COLLATE DATABASE_DEFAULT
    INNER JOIN
        -- Base header: provides the canonical BC shipment No_
        [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Header$437dbf0e-84ff-417a-965d-ed2bb9650972] AS H_Base
            ON  H_Base.[No_] = H_Ext.[No_]
    INNER JOIN
        -- Shipment line: contains Unit Price, keyed on the BC shipment No_
        [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Line$437dbf0e-84ff-417a-965d-ed2bb9650972] AS sl
            ON  sl.[Document No_] COLLATE DATABASE_DEFAULT
              = H_Base.[No_]      COLLATE DATABASE_DEFAULT
            AND sl.[No_]          COLLATE DATABASE_DEFAULT
              = ile.[Item No_]    COLLATE DATABASE_DEFAULT
            AND sl.[Type] = 2     -- Type 2 = Item
    LEFT JOIN
        -- Item master (local synonym): Description, VRP eCode Value, CodMinisteriale
        [dbo].[Ser-Vis$Item] AS itm
            ON  itm.[No_] COLLATE DATABASE_DEFAULT
              = ile.[Item No_] COLLATE DATABASE_DEFAULT
    WHERE
        ile.[Reason Code] COLLATE DATABASE_DEFAULT = 'VENDITA'
        AND ile.[Entry Type] = 1       -- 1 = Sale
        AND ile.[Quantity]   <> 0
        AND sl.[Unit Price]  > 0
    GROUP BY
        ile.[Item No_] COLLATE DATABASE_DEFAULT;

    -- ----------------------------------------------------------------
    -- Step 2 – Identify rows that need INSERT (new item) or
    --          UPDATE (price has gone up)
    -- ----------------------------------------------------------------
    CREATE TABLE #Changes
    (
        [Item No_]          NVARCHAR(50)   COLLATE DATABASE_DEFAULT NOT NULL,
        [Description]       NVARCHAR(100)  COLLATE DATABASE_DEFAULT NULL,
        [VRP eCode Value]   NVARCHAR(50)   COLLATE DATABASE_DEFAULT NULL,
        [CodMinisteriale]   NVARCHAR(50)   COLLATE DATABASE_DEFAULT NULL,
        [Old Price]         DECIMAL(18, 4) NULL,      -- NULL for brand-new items
        [New Price]         DECIMAL(18, 4) NOT NULL,
        [Last Sale Date]    DATE           NOT NULL,
        [Is New Item]       BIT            NOT NULL
    );

    INSERT INTO #Changes ([Item No_], [Description], [VRP eCode Value], [CodMinisteriale], [Old Price], [New Price], [Last Sale Date], [Is New Item])
    SELECT
        s.[Item No_],
        s.[Description],
        s.[VRP eCode Value],
        s.[CodMinisteriale],
        t.[Max Sale Price]                                              AS [Old Price],
        s.[Max Sale Price]                                              AS [New Price],
        s.[Last Sale Date],
        CASE WHEN t.[Item No_] IS NULL THEN 1 ELSE 0 END               AS [Is New Item]
    FROM      #SourcePrices              s
    LEFT JOIN [dbo].[ItemMaxSalePrice]   t  ON t.[Item No_] = s.[Item No_]
    WHERE
        t.[Item No_] IS NULL                        -- brand-new item
        OR s.[Max Sale Price] > t.[Max Sale Price]; -- price has risen

    -- ----------------------------------------------------------------
    -- Step 3 – Apply changes via MERGE
    -- ----------------------------------------------------------------
    IF EXISTS (SELECT 1 FROM #Changes)
    BEGIN
        MERGE [dbo].[ItemMaxSalePrice] AS Target
        USING #Changes                 AS Source
            ON Target.[Item No_] = Source.[Item No_]

        WHEN MATCHED THEN
            UPDATE SET
                [Max Sale Price]  = Source.[New Price],
                [Last Sale Date]  = Source.[Last Sale Date],
                [Last Updated]    = SYSUTCDATETIME()

        WHEN NOT MATCHED BY TARGET THEN
            INSERT ([Item No_], [Max Sale Price], [Last Sale Date], [Last Updated])
            VALUES (Source.[Item No_], Source.[New Price], Source.[Last Sale Date], SYSUTCDATETIME());

        -- ------------------------------------------------------------
        -- Step 4 – Write audit rows to ItemMaxSalePriceHistory
        -- ------------------------------------------------------------
        INSERT INTO [dbo].[ItemMaxSalePriceHistory]
            ([Item No_], [Old Price], [New Price], [Sale Date], [Is New Item], [Changed At])
        SELECT
            [Item No_],
            [Old Price],
            [New Price],
            [Last Sale Date],
            [Is New Item],
            SYSUTCDATETIME()
        FROM #Changes;

        -- ------------------------------------------------------------
        -- Step 5 – Build and send HTML e-mail notification
        -- ------------------------------------------------------------
        DECLARE
            @UpdatedCount INT      = (SELECT COUNT(*) FROM #Changes WHERE [Is New Item] = 0),
            @NewCount     INT      = (SELECT COUNT(*) FROM #Changes WHERE [Is New Item] = 1),
            @EmailSubject NVARCHAR(255),
            @EmailBody    NVARCHAR(MAX);

        SET @EmailSubject =
            N'[Prezzi Vendita] Aggiornamento del '
            + CONVERT(NVARCHAR(20), GETDATE(), 105)
            + N' ore ' + LEFT(CONVERT(NVARCHAR(8), GETDATE(), 108), 5);

        SET @EmailBody =
            N'<html><body style="font-family:Segoe UI,Arial,sans-serif;font-size:13px;color:#222;">'
            + N'<h2 style="color:#1a5276;border-bottom:2px solid #2e86c1;padding-bottom:6px;">'
            + N'  Aggiornamento Prezzi di Vendita</h2>'
            + N'<p>Aggiornamento eseguito: <strong>'
            +   CONVERT(NVARCHAR(20), GETDATE(), 120)
            + N'</strong></p>'
            + N'<ul>'
            + N'  <li>Articoli con prezzo aumentato: <strong>' + CAST(@UpdatedCount AS NVARCHAR) + N'</strong></li>'
            + N'  <li>Nuovi articoli inseriti:       <strong>' + CAST(@NewCount     AS NVARCHAR) + N'</strong></li>'
            + N'</ul>'
            + N'<table border="1" cellpadding="6" cellspacing="0" '
            + N'  style="border-collapse:collapse;min-width:600px;">'
            + N'<thead>'
            + N'<tr style="background:#2e86c1;color:#fff;text-align:left;">'
            + N'  <th>Articolo</th>'
            + N'  <th>Descrizione</th>'
            + N'  <th>EAN</th>'
            + N'  <th>Farmadati</th>'
            + N'  <th style="text-align:right;">Prezzo Precedente (€)</th>'
            + N'  <th style="text-align:right;">Nuovo Prezzo (€)</th>'
            + N'  <th>Ultima Vendita</th>'
            + N'  <th>Tipo</th>'
            + N'</tr></thead><tbody>';

        -- Append one row per changed item (string aggregation via SELECT)
        SELECT @EmailBody = @EmailBody
            + N'<tr style="background:' + CASE ROW_NUMBER() OVER (ORDER BY c.[Item No_]) % 2 WHEN 0 THEN N'#eaf4fb' ELSE N'#fff' END + N';">'
            + N'<td><code>' + c.[Item No_] + N'</code></td>'
            + N'<td>' + ISNULL(c.[Description], N'') + N'</td>'
            + N'<td>' + ISNULL(NULLIF(LTRIM(RTRIM(c.[VRP eCode Value])), N''), N'&mdash;') + N'</td>'
            + N'<td>' + ISNULL(NULLIF(LTRIM(RTRIM(c.[CodMinisteriale])), N''), N'&mdash;') + N'</td>'
            + N'<td style="text-align:right;">'
            +   ISNULL(REPLACE(FORMAT(c.[Old Price], 'N2', 'it-IT'), ',', '.'), N'<em>N/A</em>')
            + N'</td>'
            + N'<td style="text-align:right;color:green;font-weight:bold;">'
            +   REPLACE(FORMAT(c.[New Price], 'N2', 'it-IT'), ',', '.')
            + N'</td>'
            + N'<td>' + CONVERT(NVARCHAR, c.[Last Sale Date], 105) + N'</td>'
            + N'<td>' + CASE c.[Is New Item] WHEN 1 THEN N'Nuovo articolo' ELSE N'Prezzo aumentato' END + N'</td>'
            + N'</tr>'
        FROM #Changes c
        ORDER BY c.[Item No_];

        SET @EmailBody = @EmailBody
            + N'</tbody></table>'
            + N'<p style="color:#888;font-size:11px;margin-top:20px;">'
            + N'Messaggio generato automaticamente da <em>usp_UpdateItemMaxSalePrice</em> su '
            + @@SERVERNAME + N'.</p>'
            + N'</body></html>';

        EXEC msdb.dbo.sp_send_dbmail
            @profile_name          = 'Invio mail',
            @recipients            = 'domenico.camasta@gmail.com;', 
            @copy_recipients       = '', 
            @blind_copy_recipients = '',
            @subject               = @EmailSubject,
            @body                  = @EmailBody,
            @body_format           = 'HTML';

        PRINT CAST(@UpdatedCount + @NewCount AS VARCHAR)
            + ' record aggiornati/inseriti. Email inviata.';
    END
    ELSE
    BEGIN
        PRINT 'Nessun aggiornamento necessario.';
    END

    -- ----------------------------------------------------------------
    -- Cleanup temp tables
    -- ----------------------------------------------------------------
    DROP TABLE IF EXISTS #SourcePrices;
    DROP TABLE IF EXISTS #Changes;
END;
GO
