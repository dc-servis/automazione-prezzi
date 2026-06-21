CREATE VIEW [SerVisOldestSaleTracking] AS
SELECT 
    H_Base.[No_] AS [Internal_SR_No],
    H_Ext.[Nr_ Bolla Definitiva] AS [MVS_Bolla_No],
    L_Base.[No_] AS [Item_No],
    -- We use a Subquery or CROSS APPLY to get the first Lot assigned to this item on this document
    (SELECT TOP 1 [Lot No_] 
     FROM [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Item Ledger Entry$437dbf0e-84ff-417a-965d-ed2bb9650972] 
     WHERE [Item No_] = L_Base.[No_] 
       AND ([Document No_] = H_Base.[No_] OR [Document No_] = H_Ext.[Nr_ Bolla Definitiva])
       AND [Lot No_] <> ''
    ) AS [Lot_Number],
    L_Base.[Unit Price],
    H_Base.[Posting Date],
    H_Base.[Sell-to Customer Name]
FROM 
    [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Header$437dbf0e-84ff-417a-965d-ed2bb9650972] AS H_Base
INNER JOIN 
    [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Header$eb03b4b9-5b68-4e34-8fdf-743c67fd707e] AS H_Ext
    ON H_Base.[No_] = H_Ext.[No_]
INNER JOIN 
    [192.168.20.100].[BC203-Prod].[dbo].[SER-VIS$Sales Shipment Line$437dbf0e-84ff-417a-965d-ed2bb9650972] AS L_Base
    ON H_Base.[No_] = L_Base.[Document No_]
WHERE 
    L_Base.[Type] = 2; -- Type 2 = Item;