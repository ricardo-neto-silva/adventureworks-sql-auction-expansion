USE AdventureWorks;
GO

--Checking earliest and latest order dates to understand time range of available sales data
SELECT MIN(soh.OrderDate), MAX(soh.OrderDate)
FROM Sales.SalesOrderHeader AS soh
GO

-- Declaring variable to dinamically fetch time periods for analysis
DECLARE @MaxOrderDate DATE = (SELECT MAX(OrderDate) FROM Sales.SalesOrderHeader);

-- Top 30 store sales in the last 24 months
DROP TABLE IF EXISTS #Top30LastYear;
SELECT TOP 30
    C.StoreID AS StoreEntityID,
    SUM(SOH.TotalDue) AS TotalStorePurchases,
    A.City,
    SP.Name AS StateProvince,
    CR.Name AS CountryRegion
INTO #Top30LastYear
FROM Sales.SalesOrderHeader AS SOH
JOIN Sales.Customer AS C
  ON SOH.CustomerID = C.CustomerID
  AND C.StoreID  IS NOT NULL  -- only store customers
JOIN Sales.Store AS S
  ON C.StoreID = S.BusinessEntityID
-- use the address actually billed on each order
JOIN Person.Address AS A
  ON SOH.BillToAddressID = A.AddressID
JOIN Person.StateProvince AS SP
  ON A.StateProvinceID = SP.StateProvinceID
JOIN Person.CountryRegion AS CR
  ON SP.CountryRegionCode = CR.CountryRegionCode
WHERE
    CR.Name = 'United States'
    AND SOH.OrderDate 
        BETWEEN DATEADD(year, -2, @MaxOrderDate) AND @MaxOrderDate
GROUP BY
    C.StoreID, A.City, SP.Name, CR.Name
ORDER BY
    SUM(SOH.TotalDue) DESC;


-- 2. Excluded cities = where top 30 stores are located
DROP TABLE IF EXISTS #ExcludedCities;
SELECT DISTINCT
    City, StateProvince, CountryRegion
INTO #ExcludedCities
FROM #Top30LastYear;

SELECT * FROM #ExcludedCities

-- 3. Sum up individual (“IN”) customer sales by city, excluding store cities
DROP TABLE IF EXISTS #CitySales;
SELECT
    A.City,
    SP.Name              AS StateProvince,
    CR.Name              AS CountryRegion,
    SUM(SOH.TotalDue)    AS TotalRetailSales
INTO #CitySales
FROM Sales.SalesOrderHeader AS SOH
JOIN Sales.Customer AS C 
  ON SOH.CustomerID = C.CustomerID
  AND C.StoreID IS NULL -- only individual customers
JOIN Person.Person AS P
  ON C.PersonID   = P.BusinessEntityID
  AND P.PersonType = 'IN' -- retail customers
JOIN Person.Address AS A
  ON SOH.BillToAddressID = A.AddressID
JOIN Person.StateProvince AS SP
  ON A.StateProvinceID = SP.StateProvinceID
JOIN Person.CountryRegion AS CR
  ON SP.CountryRegionCode = CR.CountryRegionCode
LEFT JOIN #ExcludedCities AS EC
  ON  A.City = EC.City
  AND SP.Name = EC.StateProvince
  AND CR.Name = EC.CountryRegion
WHERE
    CR.Name = 'United States'
    AND SOH.OrderDate 
        BETWEEN DATEADD(year, -2, @MaxOrderDate) AND @MaxOrderDate
    AND EC.City IS NULL  -- filter out store cities
GROUP BY
    A.City, SP.Name, CR.Name;
GO

-- 4. Return the top 10 cities by retail sales (excluding cities where top30 stores are located)
SELECT TOP 10
    City,
    StateProvince,
    CountryRegion,
    TotalRetailSales
FROM #CitySales
ORDER BY TotalRetailSales DESC;
