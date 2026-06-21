ALTER PROCEDURE [dbo].[usp_UpdateItemMaxSalePrice]
    @SendEmail BIT = 1  -- Set to 0 to suppress email (useful for first run)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- ----------------------------------------------------------------
    -- Step 1 - Read current lot-based prices from BC
    --
    --  Source: BC Item Ledger Entry (sales from January 2024, oldest available)
    --  Join:   Price List Line (Source Type = 60000, highest Price List Code starting with "L")
    --  Price:  Associated Price = Unit Price * 2
    -- ----------------------------------------------------------------
    CREATE TABLE #SourcePrices
    (
        [Item No_]              NVARCHAR(50)   COLLATE DATABASE_DEFAULT NOT NULL,
        [Lot_No]                NVARCHAR(50)   COLLATE DATABASE_DEFAULT NOT NULL,
        [Product_Description]   NVARCHAR(200)  COLLATE DATABASE_DEFAULT NULL,
        [Original_Unit_Price]   DECIMAL(18, 4) NOT NULL,
        [Associated_Price]      DECIMAL(18, 4) NOT NULL,
        [Last_Sale_Date]        DATE           NOT NULL,
        [Document_No]           NVARCHAR(50)   COLLATE DATABASE_DEFAULT NULL,
        [Customer_Name]         NVARCHAR(100)  COLLATE DATABASE_DEFAULT NULL
    );

    INSERT INTO #SourcePrices ([Item No_], [Lot_No], [Product_Description], [Original_Unit_Price], [Associated_Price], [Last_Sale_Date], [Document_No], [Customer_Name])
    SELECT 
        ile.[Item No_] COLLATE DATABASE_DEFAULT,
        ile.[Lot No_] COLLATE DATABASE_DEFAULT,
        MAX(itm.[Description]) COLLATE DATABASE_DEFAULT AS [Product_Description],
        pll.[Unit Price] AS [Original_Unit_Price],
        pll.[Unit Price] * 2 AS [Associated_Price],
        MAX(ile.[Posting Date]) AS [Last_Sale_Date],
        MAX(ile.[Document No_]) COLLATE DATABASE_DEFAULT AS [Document_No],
        MAX(H_Base.[Sell-to Customer Name]) COLLATE DATABASE_DEFAULT AS [Customer_Name]
    FROM 
        [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Item Ledger Entry$437dbf0e-84ff-417a-965d-ed2bb9650972] ile
    INNER JOIN 
        [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Price List Line$437dbf0e-84ff-417a-965d-ed2bb9650972] pll
        ON pll.[Source Type] = 60000
        AND pll.[Source No_] = ile.[Lot No_]
        AND pll.[Asset No_] = ile.[Item No_]
        AND pll.[Price List Code] LIKE 'L%'
        AND pll.[Price List Code] = (
            SELECT MAX([Price List Code]) 
            FROM [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Price List Line$437dbf0e-84ff-417a-965d-ed2bb9650972]
            WHERE [Source Type] = 60000
              AND [Source No_] = ile.[Lot No_]
              AND [Asset No_] = ile.[Item No_]
              AND [Price List Code] LIKE 'L%'
        )
    LEFT JOIN 
        [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Header$eb03b4b9-5b68-4e34-8fdf-743c67fd707e] H_Ext
        ON H_Ext.[Nr_ Bolla Definitiva] COLLATE DATABASE_DEFAULT = ile.[Document No_] COLLATE DATABASE_DEFAULT
    LEFT JOIN 
        [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Header$437dbf0e-84ff-417a-965d-ed2bb9650972] H_Base
        ON H_Base.[No_] COLLATE DATABASE_DEFAULT = H_Ext.[No_] COLLATE DATABASE_DEFAULT
    LEFT JOIN 
        [dbo].[Ser-Vis$Item] AS itm
        ON itm.[No_] COLLATE DATABASE_DEFAULT = ile.[Item No_] COLLATE DATABASE_DEFAULT
    WHERE 
        ile.[Entry Type] = 1  -- Sales
        AND ile.[Posting Date] >= '1900-01-01'
        AND ile.[Lot No_] IS NOT NULL 
        AND ile.[Lot No_] <> ''
    GROUP BY 
        ile.[Item No_],
        ile.[Lot No_],
        pll.[Unit Price];

    -- ----------------------------------------------------------------
    -- Step 2 - Identify rows that need INSERT (new lot) or
    --          UPDATE (associated price has gone up)
    -- ----------------------------------------------------------------
    CREATE TABLE #Changes
    (
        [Item No_]              NVARCHAR(50)   COLLATE DATABASE_DEFAULT NOT NULL,
        [Lot_No]                NVARCHAR(50)   COLLATE DATABASE_DEFAULT NOT NULL,
        [Product_Description]   NVARCHAR(200)  COLLATE DATABASE_DEFAULT NULL,
        [Old_Price]             DECIMAL(18, 4) NULL,      -- NULL for brand-new lots
        [Old_Associated_Price]  DECIMAL(18, 4) NULL,      -- NULL for brand-new lots
        [New_Price]             DECIMAL(18, 4) NOT NULL,
        [New_Associated_Price]  DECIMAL(18, 4) NOT NULL,
        [Last_Sale_Date]        DATE           NOT NULL,
        [Is_New_Lot]            BIT            NOT NULL,
        [Document_No]           NVARCHAR(50)   COLLATE DATABASE_DEFAULT NULL,
        [Customer_Name]         NVARCHAR(100)  COLLATE DATABASE_DEFAULT NULL
    );

    ;WITH LastItemPrice AS (
        SELECT [Item No_], [Original_Unit_Price], [Associated_Price]
        FROM (
            SELECT [Item No_], [Original_Unit_Price], [Associated_Price],
                   ROW_NUMBER() OVER (
                       PARTITION BY [Item No_]
                       ORDER BY [Last Sale Date] DESC
                   ) AS rn
            FROM [dbo].[ItemMaxSalePrice]
        ) sub
        WHERE rn = 1
    )
    INSERT INTO #Changes ([Item No_], [Lot_No], [Product_Description], [Old_Price], [Old_Associated_Price], [New_Price], [New_Associated_Price], [Last_Sale_Date], [Is_New_Lot], [Document_No], [Customer_Name])
    SELECT
        s.[Item No_],
        s.[Lot_No],
        s.[Product_Description],
        CASE WHEN t.[Item No_] IS NULL
             THEN lip.[Original_Unit_Price]     -- prezzo unit. ultimo lotto stesso articolo
             ELSE t.[Original_Unit_Price]
        END                                                             AS [Old_Price],
        CASE WHEN t.[Item No_] IS NULL
             THEN lip.[Associated_Price]        -- prezzo ass. ultimo lotto stesso articolo
             ELSE t.[Associated_Price]
        END                                                             AS [Old_Associated_Price],
        s.[Original_Unit_Price]                                         AS [New_Price],
        s.[Associated_Price]                                            AS [New_Associated_Price],
        s.[Last_Sale_Date],
        CASE WHEN t.[Item No_] IS NULL THEN 1 ELSE 0 END               AS [Is_New_Lot],
        s.[Document_No],
        s.[Customer_Name]
    FROM      #SourcePrices              s
    LEFT JOIN [dbo].[ItemMaxSalePrice]   t   ON t.[Item No_] = s.[Item No_] AND t.[Lot_No] = s.[Lot_No]
    LEFT JOIN LastItemPrice              lip ON lip.[Item No_] = s.[Item No_]
    WHERE
        -- Nuovo lotto: solo se prezzo maggiore dell'ultimo lotto dello stesso articolo
        (t.[Item No_] IS NULL
         AND s.[Associated_Price] > lip.[Associated_Price])
        -- Lotto esistente: prezzo aumentato
        OR (t.[Item No_] IS NOT NULL AND s.[Associated_Price] > t.[Associated_Price]);

    -- ----------------------------------------------------------------
    -- Step 3 - Apply changes via MERGE
    -- ----------------------------------------------------------------
    IF EXISTS (SELECT 1 FROM #Changes)
    BEGIN
        MERGE [dbo].[ItemMaxSalePrice] AS Target
        USING #Changes                 AS Source
            ON Target.[Item No_] = Source.[Item No_]
            AND Target.[Lot_No] = Source.[Lot_No]

        WHEN MATCHED THEN
            UPDATE SET
                [Original_Unit_Price]   = Source.[New_Price],
                [Associated_Price]      = Source.[New_Associated_Price],
                [Product_Description]   = Source.[Product_Description],
                [Max Sale Price]        = Source.[New_Associated_Price],
                [Last Sale Date]        = Source.[Last_Sale_Date],
                [Last Updated]          = SYSUTCDATETIME()

        WHEN NOT MATCHED BY TARGET THEN
            INSERT ([Item No_], [Lot_No], [Original_Unit_Price], [Associated_Price], [Product_Description], [Max Sale Price], [Last Sale Date], [Last Updated])
            VALUES (Source.[Item No_], Source.[Lot_No], Source.[New_Price], Source.[New_Associated_Price], Source.[Product_Description], Source.[New_Associated_Price], Source.[Last_Sale_Date], SYSUTCDATETIME());

        -- ------------------------------------------------------------
        -- Step 4 - Write audit rows to ItemMaxSalePriceHistory
        -- ------------------------------------------------------------
        INSERT INTO [dbo].[ItemMaxSalePriceHistory]
            ([Item No_], [Lot_No], [Old Price], [New Price], [Original_Unit_Price], [Associated_Price], [Product_Description], [Sale Date], [Is New Item], [Changed At])
        SELECT
            [Item No_],
            [Lot_No],
            [Old_Associated_Price],
            [New_Associated_Price],
            [New_Price],
            [New_Associated_Price],
            [Product_Description],
            [Last_Sale_Date],
            [Is_New_Lot],
            SYSUTCDATETIME()
        FROM #Changes;

        -- ------------------------------------------------------------
        -- Step 5 - Build and send HTML e-mail notification
        -- ------------------------------------------------------------
        DECLARE
            @UpdatedCount INT      = (SELECT COUNT(*) FROM #Changes WHERE [Is_New_Lot] = 0),
            @NewCount     INT      = (SELECT COUNT(*) FROM #Changes WHERE [Is_New_Lot] = 1),
            @EmailSubject NVARCHAR(255),
            @EmailBody    NVARCHAR(MAX);

        PRINT CAST(@UpdatedCount + @NewCount AS VARCHAR)
            + ' record da aggiornare/inserire ('
            + CAST(@UpdatedCount AS VARCHAR) + ' aggiornati, '
            + CAST(@NewCount AS VARCHAR) + ' nuovi).';

        IF @SendEmail = 1
        BEGIN
            SET @EmailSubject =
                N'[Prezzi Vendita - Lotto] Aggiornamento del '
                + CONVERT(NVARCHAR(20), GETDATE(), 105)
                + N' ore ' + LEFT(CONVERT(NVARCHAR(8), GETDATE(), 108), 5);

            SET @EmailBody =
                N'<html><body style="font-family:Segoe UI,Arial,sans-serif;font-size:13px;color:#222;">'
                + N'<h2 style="color:#1a5276;border-bottom:2px solid #2e86c1;padding-bottom:6px;">'
                + N'  Aggiornamento Prezzi di Vendita per Lotto</h2>'
                + N'<p>Aggiornamento eseguito: <strong>'
                +   CONVERT(NVARCHAR(20), GETDATE(), 120)
                + N'</strong></p>'
                + N'<ul>'
                + N'  <li>Lotti con prezzo associato aumentato: <strong>' + CAST(@UpdatedCount AS NVARCHAR) + N'</strong></li>'
                + N'  <li>Nuovi lotti inseriti:                   <strong>' + CAST(@NewCount     AS NVARCHAR) + N'</strong></li>'
                + N'</ul>'
                + N'<table border="1" cellpadding="6" cellspacing="0" '
                + N'  style="border-collapse:collapse;min-width:800px;">'
                + N'<thead>'
                + N'<tr style="background:#2e86c1;color:#fff;text-align:left;">'
                + N'  <th>Articolo</th>'
                + N'  <th>Descrizione</th>'
                + N'  <th>Lotto</th>'
                + N'  <th style="text-align:right;">Pr. vecchio</th>'
                + N'  <th style="text-align:right;">Pr. nuovo</th>'
                + N'  <th>Vendita</th>'
                + N'  <th>Documento</th>'
                + N'  <th>Cliente</th>'
                + N'  <th>Motivo</th>'
                + N'</tr></thead><tbody>';

            -- Append one row per changed lot (string aggregation via SELECT)
            SELECT @EmailBody = @EmailBody
                + N'<tr style="background:' + CASE ROW_NUMBER() OVER (ORDER BY c.[Item No_], c.[Lot_No]) % 2 WHEN 0 THEN N'#eaf4fb' ELSE N'#fff' END + N';">'
                + N'<td><code>' + c.[Item No_] + N'</code></td>'
                + N'<td>' + ISNULL(c.[Product_Description], N'') + N'</td>'
                + N'<td><code>' + c.[Lot_No] + N'</code></td>'
                + N'<td style="text-align:right;">'
                +   CASE WHEN c.[Old_Associated_Price] IS NULL THEN N'&mdash;' ELSE REPLACE(FORMAT(c.[Old_Associated_Price], 'N2', 'it-IT'), ',', '.') END
                + N'</td>'
                + N'<td style="text-align:right;color:green;font-weight:bold;">'
                +   REPLACE(FORMAT(c.[New_Associated_Price], 'N2', 'it-IT'), ',', '.')
                + N'</td>'
                + N'<td>' + CONVERT(NVARCHAR, c.[Last_Sale_Date], 105) + N'</td>'
                + N'<td>' + ISNULL(c.[Document_No], N'') + N'</td>'
                + N'<td>' + ISNULL(c.[Customer_Name], N'') + N'</td>'
                + N'<td>' + CASE c.[Is_New_Lot] WHEN 1 THEN N'Nuovo lotto/prezzo' ELSE N'Prezzo aumentato' END + N'</td>'
                + N'</tr>'
            FROM #Changes c
            ORDER BY c.[Item No_], c.[Lot_No];

            SET @EmailBody = @EmailBody
                + N'</tbody></table>'
                + N'<p style="color:#888;font-size:11px;margin-top:20px;">'
                + N'Messaggio generato automaticamente da <em>usp_UpdateItemMaxSalePrice</em> su '
                + @@SERVERNAME + N'.<br>'
                + N'Nuovo Prezzo = Prezzo Listino &times; 2</p>'
                + N'</body></html>';

            EXEC msdb.dbo.sp_send_dbmail
                @profile_name          = 'Invio mail',
                @recipients            = 'domenico.camasta@gmail.com;massimiliano.zaccarini@drgiorgini.com;silvano.montevecchi@drgiorgini.com', 
                @copy_recipients       = '', 
                @blind_copy_recipients = '',
                @subject               = @EmailSubject,
                @body                  = @EmailBody,
                @body_format           = 'HTML';

            PRINT 'Email inviata.';
        END
        ELSE
        BEGIN
            PRINT 'Email NON inviata (suppressed).';
        END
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
