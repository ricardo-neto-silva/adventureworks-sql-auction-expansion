USE AdventureWorks;
GO
--Creating the SCHEMA Auction with idempotency
IF SCHEMA_ID('Auction') IS NULL  
    EXEC('CREATE SCHEMA Auction');  
GO

-- Deleting the tables we create for idempotency, the order is so that there is no conflicts with the FK
DROP TABLE IF EXISTS Auction.Bids;
GO
DROP TABLE IF EXISTS Auction.Auctions;
GO
DROP TABLE IF EXISTS Auction.StatusMapping;
GO
DROP TABLE IF EXISTS Auction.Thresholds;
GO
--Create the Theresholds table
CREATE TABLE Auction.Thresholds (
    ThresholdID INT IDENTITY PRIMARY KEY,
	MinBidStartManufacturedMultiplier DECIMAL(4,2) NOT NULL,
	MinBidStartOthersMultiplier DECIMAL(4,2) NOT NULL,
	MinBid DECIMAL(12,2) NOT NULL,
    MaxBidMultiplier DECIMAL(4,2) NOT NULL,
	StartAuctionDate DATETIME NOT NULL,
    EndAuctionDate DATETIME NOT NULL
);
GO

-- Inserting the values for this particular auction campaign
IF NOT EXISTS (SELECT 1 FROM Auction.Thresholds)
BEGIN
    INSERT INTO Auction.Thresholds (MinBidStartManufacturedMultiplier, MinBidStartOthersMultiplier, MinBid, MaxBidMultiplier, StartAuctionDate, EndAuctionDate)
    VALUES (0.75, 0.50, 0.05, 1.00, '2025-11-16 00:00:00', '2025-11-30 23:59:59');
END
GO

--Creating the Status of an action table
CREATE TABLE Auction.StatusMapping (
    AuctionStatusID INT PRIMARY KEY,
    StatusDescription NVARCHAR(20) NOT NULL
);
GO
--Inserting the types of status that an auction can have
INSERT INTO Auction.StatusMapping (AuctionStatusID, StatusDescription)
VALUES
    (1, 'Active'),
    (2, 'Cancelled'),
    (3, 'Sold'),
    (4, 'Expired');
GO

--Creating the table for the auctions
CREATE TABLE Auction.Auctions (
    AuctionID INT IDENTITY(1,1) PRIMARY KEY,
	ProductID INT NOT NULL,
	ThresholdID INT NOT NULL,
	CreatedDate DATETIME NOT NULL DEFAULT GETDATE(),
    ExpireDate DATETIME NOT NULL DEFAULT DATEADD(WEEK, 1, GETDATE()),
    ProductListedPrice DECIMAL(12,2) NOT NULL,
	InitialBidPrice DECIMAL(12,2) NOT NULL,
	HighestBid DECIMAL (12,2) NULL,
    AuctionStatusID INT NOT NULL DEFAULT 1,
	WinnerUserID INT NULL,

    FOREIGN KEY (ProductID) REFERENCES Production.Product(ProductID),
	FOREIGN KEY (ThresholdID) REFERENCES Auction.Thresholds(ThresholdID),
	FOREIGN KEY (AuctionStatusID) REFERENCES Auction.StatusMapping(AuctionStatusID),
);
GO

--Index criation for Auction.Auctions table with idempotency
IF NOT EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Auctions_ProductID')
	CREATE NONCLUSTERED INDEX IX_Auctions_ProductID --Better read for uspAddProductToAuction (WHERE ProductID = @ProductID)
	  ON Auction.Auctions (ProductID)
	 ;
GO

--Creating the biding table
CREATE TABLE Auction.Bids (
    BidID INT IDENTITY(1,1) PRIMARY KEY,
    AuctionID INT NOT NULL,
    CustomerID INT NOT NULL,
    BidAmount DECIMAL(12,2) NOT NULL,
    BidTime DATETIME NOT NULL DEFAULT GETDATE(),

    FOREIGN KEY (CustomerID) REFERENCES Sales.Customer(CustomerID),
    FOREIGN KEY (AuctionID) REFERENCES Auction.Auctions(AuctionID)
);
GO

--Index criation for Auction.Bids table with idempotency
IF NOT EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Bids_AuctionID')
	CREATE NONCLUSTERED INDEX IX_Bids_AuctionID
	  ON Auction.Bids (AuctionID); -- Better read for uspTryBidProduct, by facilitating the reading of Auction ID.
	  ;
 GO

IF NOT EXISTS (SELECT * FROM sys.indexes WHERE name = 'IX_Bids_CustomerTime')
	 CREATE NONCLUSTERED INDEX IX_Bids_CustomerTime
	  ON Auction.Bids (CustomerID, BidTime DESC) -- Better read for uspListBidsOffersHistory by filtering for CustomerID and BidTime. The index is compost, because we ORDER BY the bid time.
	 ;
 GO

--Creating the stored procedure uspAddProductToAuction with idempotency, and the parameters defined by the project
CREATE OR ALTER PROCEDURE Auction.uspAddProductToAuction @ProductID INT, @ExpireDate DATETIME = NULL, @InitialBidPrice MONEY = NULL
AS
BEGIN
	BEGIN TRY
		BEGIN TRANSACTION;
			-- Declaring the variables we gonna use for the stored procedure
			DECLARE @ProductPrice MONEY;
			DECLARE @MakeFlag BIT;
			DECLARE @SellEndDate DATETIME;
			DECLARE @DiscontinuedDate DATETIME;
			-- Retrieving product information
			SELECT 
				@ProductPrice = ListPrice,
				@MakeFlag = MakeFlag,
				@DiscontinuedDate = DiscontinuedDate,
				@SellEndDate = SellEndDate
			FROM Production.Product
			WHERE ProductID = @ProductID;

			-- Declaring the variables we gonna use for the stored procedure
			DECLARE @ThresholdID INT;
			DECLARE @MinBidStartOthersMultiplier DECIMAL(4,2);
			DECLARE @MinBidStartManufacturedMultiplier DECIMAL(4,2);
			DECLARE @EndAuctionDate DATETIME
			DECLARE @MaxBidMultiplier DECIMAL(4,2)
			-- Retrieving Thresholds informations
			-- In this stored procedure we always assume the auctions will be created with one Threshould already created, otherwise we would need to add @ThresholdsID to the stored procedures parameters
			SELECT 
				@ThresholdID = ThresholdID,
				@MinBidStartOthersMultiplier = MinBidStartOthersMultiplier,
				@MinBidStartManufacturedMultiplier = MinBidStartManufacturedMultiplier,
				@EndAuctionDate = EndAuctionDate,
				@MaxBidMultiplier = MaxBidMultiplier
			FROM  Auction.Thresholds
			WHERE ThresholdID = 1;

			-- If Expired Date isnt defined put the limit of one week
			IF @ExpireDate IS NULL
			BEGIN
				SET @ExpireDate = DATEADD(WEEK, 1, GETDATE());
			END

			-- IF Initial Bid Price isnt defined put the standart threshold defined for this aution campaign
			IF @InitialBidPrice IS NULL
			BEGIN
				IF @MakeFlag = 0
					SET @InitialBidPrice = @ProductPrice * @MinBidStartManufacturedMultiplier;
				ELSE
					SET @InitialBidPrice = @ProductPrice * @MinBidStartOthersMultiplier; 
			END
			-- Errors
			--In case the Product doesnt exist
			IF @ProductID IS NULL OR NOT EXISTS (SELECT * FROM Production.Product WHERE ProductID = @ProductID)
			BEGIN
				THROW 50001, 'Error adding the product to the auction. The auctioned product doesnt exist' ,1;
			END
			--In case the Product is already being auctioned
			IF EXISTS (SELECT * FROM Auction.Auctions WHERE ProductID = @ProductID AND AuctionStatusID = 1)
			BEGIN
				THROW 50002, 'Error adding the product to the auction. The auctioned product is already being auctioned' ,1;
			END
			--In case the Product is discontinued
			IF (@DiscontinuedDate IS NOT NULL OR @SellEndDate IS NOT NULL)
			BEGIN
				THROW 50003, 'Error adding the product to the auction. The product has been discontinued.', 1;
			END	
			-- In case the Product exists, but the price is null or 0
			IF @ProductPrice IS NULL OR @ProductPrice = 0
			BEGIN
				THROW 50004, 'Error adding the product to the auction. The auctioned product doesnt have a listed price' ,1;
			END
			--In case the Expired Date is higher than the campaign end time
			IF (@ExpireDate > @EndAuctionDate)
			BEGIN
				THROW 50005, 'Error adding the product to the auction. The expired date must be withing the campaign time.', 1;
			END
			--In case the expired date is less than the current date
			IF @ExpireDate < GETDATE()
			BEGIN
				THROW 50006, 'Error adding the product to the auction. The exired date must be atleast after the current date', 1;
			END
			--In case the initial bid price is inferior to what was deffined in the Thresolds for this auction campaign
			IF @InitialBidPrice IS NOT NULL
			BEGIN
				IF (@MakeFlag = 0 AND @InitialBidPrice < @ProductPrice * @MinBidStartManufacturedMultiplier) OR (@MakeFlag = 1 AND @InitialBidPrice < @ProductPrice * @MinBidStartOthersMultiplier)
				BEGIN
					THROW 50007, 'Error adding the product to the auction. THe inical bid price for this product is lower than what is expected for this auction campaign', 1;
				END
			END

			-- Inserting the auction
			INSERT INTO Auction.Auctions (
				ProductID,
				ThresholdID,
				ProductListedPrice,
				ExpireDate,
				InitialBidPrice
			)
			VALUES (
				@ProductID,
				@ThresholdID,
				@ProductPrice,
				@ExpireDate,
				@InitialBidPrice
			);
			COMMIT TRANSACTION;
		END TRY
		BEGIN CATCH
			IF XACT_STATE() <> 0
				ROLLBACK TRANSACTION;
			THROW
		END CATCH
END;
GO

--Creating the stored procedure uspTryBidProduct with idempotency, and the parameters defined by the project
CREATE OR ALTER PROCEDURE Auction.uspTryBidProduct @ProductID INT, @CustomerID INT, @BidAmount DECIMAL(12,2) = NULL
AS
BEGIN
	BEGIN TRY
		BEGIN TRANSACTION;
			DECLARE @AuctionID INT;
			DECLARE @HighestBid DECIMAL(12,2);
			DECLARE @InitialBidPrice DECIMAL(12,2);
			DECLARE @MinBidAmount DECIMAL(12,2);
			DECLARE @MaxBidMultiplier DECIMAL(12,2);
			DECLARE @ProductPrice DECIMAL(12,2);
			DECLARE @CurrentEnd DATETIME;
			DECLARE @CreatedDate DATETIME;
			DECLARE @CurrentDate DATETIME;
						
			-- Error if the Product trying to bid is not being auctioned
			IF NOT EXISTS (SELECT * FROM Auction.Auctions where ProductID = @ProductID AND AuctionStatusID =1)
				BEGIN
					THROW 50008, 'The product is not being auctioned, or the auction for that product is no longer active.', 1;
				END

			SET @CurrentDate = GETDATE();
			
			SELECT @CreatedDate = CreatedDate, @CurrentEnd = ExpireDate, @AuctionID = AuctionID, @InitialBidPrice = InitialBidPrice
			FROM Auction.Auctions AS A WITH (UPDLOCK, HOLDLOCK)
			WHERE ProductID = @ProductID AND AuctionStatusID =1 AND ExpireDate > @CurrentDate;

			-- Error if AuctionID was not found
			IF @AuctionID IS NULL
			BEGIN
				THROW 50009, 'Auction ID could not be found for the given product.', 1;
			END;
			-- Error if the bidding date is not withing auction date

			IF @CurrentDate < @CreatedDate OR @CurrentDate > @CurrentEnd
			BEGIN
				THROW 50010, 'Bidding not allowed outside the auction period.', 1;
			END
			
			--Retrieving highest Bid
			IF EXISTS (SELECT 1 FROM Auction.Bids WHERE AuctionID = @AuctionID)
			BEGIN
				SELECT @HighestBid = MAX(BidAmount) 
				FROM Auction.Bids WITH (UPDLOCK, HOLDLOCK)
				WHERE AuctionID = @AuctionID
			END

			
			-- Retrieving MinBidAmount for setting BidAmount; MaxBidMultiplier for checking BidAmount does not exceed maximum defined value
			SELECT @MinBidAmount = MinBid, @MaxBidMultiplier = MaxBidMultiplier
			FROM Auction.Thresholds

			-- Error for missing configuration(s)
			IF @MinBidAmount IS NULL OR @MaxBidMultiplier IS NULL
			BEGIN
				THROW 50011, 'Minimum bid increment or maximum multiplier could not be retrieved.', 1;
			END;

			-- Error if the customer trying to bid is invalid
			IF @CustomerID IS NULL OR NOT EXISTS (SELECT * FROM Sales.Customer WHERE CustomerID = @CustomerID)
			BEGIN
				THROW 50012, 'The Customer trying to bid doesnt exist.', 1;
			END;
			
			-- Retrieving ProductPrice for checking BidAmount does not exceed maximum defined value
			SELECT @ProductPrice = ListPrice
			FROM Production.Product
			WHERE ProductID = @ProductID

			IF @ProductPrice IS NULL
			BEGIN
				THROW 50013, 'Product not found or has no list price.', 1;
			END

			DECLARE @MaxLimit DECIMAL(12,2) = @ProductPrice * @MaxBidMultiplier;

		    --Prevent further bids in case someone has already won
			IF @HighestBid >= @MaxLimit
				THROW 50014, 'This auction has already been won at the maximum bid.', 1;

			-- Error when BidAmount exceeds maximum defined value
			IF @BidAmount IS NOT NULL AND @BidAmount > @MaxLimit 
			BEGIN
				THROW 50015, 'The bid amount exceeds the maximum value allowed.', 1;
			END;

			-- Setting BidAmount when this is not provided
			IF @BidAmount IS NULL
			BEGIN
				SET @BidAmount = COALESCE(@HighestBid + @MinBidAmount, @InitialBidPrice ); --0.05
			-- Cap at maximum
				IF @BidAmount > @MaxLimit
					SET @BidAmount = @MaxLimit;
			END	

			-- Error when this is the first bid and it's below the InitialBidPrice
			IF @HighestBid IS NULL
			BEGIN
				IF @BidAmount < @InitialBidPrice 
				BEGIN
					THROW 50016, 'The bid amount must be at least the initial bid price.', 1;
				END;
			END;

			-- Error when BidAmount is not higher than current BidAmount plus MinBidAmount
			IF @HighestBid IS NOT NULL AND @BidAmount < @MaxLimit
			BEGIN
				IF @BidAmount < @HighestBid + @MinBidAmount
				BEGIN
					THROW 50017, 'The bid amount must be higher than the current bid plus the minimum bid amount.', 1;
				END;
			END;			
			
			-- Inserts the bid
			INSERT INTO Auction.Bids(AuctionID, CustomerID, BidAmount)
			VALUES(@AuctionID, @CustomerID, @BidAmount);
			COMMIT TRANSACTION;
			
			-- Update the highest bider for the auction of this product
			UPDATE Auction.Auctions
			SET HighestBid = @BidAmount
			WHERE AuctionID = @AuctionID;
		
	END TRY
	
	BEGIN CATCH
		IF XACT_STATE() <> 0
			ROLLBACK TRANSACTION;
		THROW;
	END CATCH;
END;
GO

--Creating the stored procedure uspRemoveProductFromAuction with idempotency, and the parameters defined by the project
CREATE OR ALTER PROCEDURE Auction.uspRemoveProductFromAuction @ProductID INT
AS
BEGIN
	BEGIN TRY
	   BEGIN TRANSACTION; 
		-- Error if there isnt an active ProductID in the auction to remove
		IF NOT EXISTS (SELECT 1 FROM Auction.Auctions WHERE ProductID = @ProductID AND AuctionStatusID = 1) 
			BEGIN
				THROW 50018, 'No active auction to remove with this product ID.', 1;
			END
		-- Updating the auction statuts
		UPDATE Auction.Auctions
		SET AuctionStatusID = 2 -- Cancelled
		WHERE ProductID = @ProductID AND AuctionStatusID = 1;
		
		COMMIT TRANSACTION;
	END TRY
	BEGIN CATCH
		IF XACT_STATE() <> 0
			ROLLBACK TRANSACTION;
		THROW
	END CATCH
END;
GO

-- Creating the stored procedure uspListBidsOffersHistory with idempotency, and the parameters defined by the project
CREATE OR ALTER PROCEDURE Auction.uspListBidsOffersHistory
    @CustomerID INT,
    @StartTime  DATETIME,
    @EndTime    DATETIME,
    @Active     BIT = 1
AS
BEGIN
    BEGIN TRY
        BEGIN TRANSACTION;

		-- Validate if the parameters are not null
		IF @CustomerID IS NULL OR @StartTime IS NULL OR @EndTime IS NULL
		BEGIN
			THROW 50019, 'The parameters cannot be null.', 1;
		END;

		-- Validate if the date interval is valid
		IF @EndTime <= @StartTime
		BEGIN
			THROW 50020, 'The provided date interval must have an end time equal to or later than its start time.', 1;
		END;

		-- Validate if the CustomerID exists in the Auction.Bids table
		IF NOT EXISTS (SELECT 1 FROM Auction.Bids WHERE CustomerID = @CustomerID)
		BEGIN
			THROW 50021, 'Customer ID doesnt exist or hasnt made a bid yet.', 1;
		END;

        -- Retrieves the customer’s bids, with auction, product and status details, in a given time range.
        -- If @Active=1, only returns bids on auctions still “Active” (status = 1); if @Active=0, returns bids on any auction state.
        -- Results are ordered by newest to oldest.

        SELECT b.BidID,
               a.ProductID,
               a.InitialBidPrice,
               b.BidAmount,
               b.BidTime,
               a.AuctionStatusID,
               p.Name AS ProductName,
               s.StatusDescription
        FROM Auction.Bids AS b
        JOIN Auction.Auctions AS a ON b.AuctionID = a.AuctionID
        JOIN Production.Product AS p ON a.ProductID = p.ProductID
        JOIN Auction.StatusMapping AS s ON a.AuctionStatusID = s.AuctionStatusID
        WHERE b.CustomerID = @CustomerID
          AND b.BidTime BETWEEN @StartTime AND @EndTime
          AND (@Active = 0 OR (@Active = 1 AND a.AuctionStatusID = 1))
        ORDER BY b.BidTime DESC;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
		IF XACT_STATE() <> 0
			ROLLBACK TRANSACTION;
		THROW
    END CATCH
END;
GO

--Creating the stored procedure uspUpdateProductAuctionStatus with idempotency, and the parameters defined by the project
CREATE OR ALTER PROCEDURE Auction.uspUpdateProductAuctionStatus
AS
BEGIN
	BEGIN TRY
		BEGIN TRANSACTION;

		-- Update sold auctions: Set the auction status to 'Sold' and update the WinnerUserID to the highest bidder
		UPDATE a
		SET 
			a.AuctionStatusID = 3,
			a.WinnerUserID = (
				SELECT TOP 1 b.CustomerID
				FROM Auction.Bids AS b
				WHERE b.AuctionID = a.AuctionID
				ORDER BY b.BidAmount DESC, b.BidTime ASC -- Order by bid amount (descending) and bid time (ascending)
			)
		FROM Auction.Auctions AS a
		WHERE a.AuctionStatusID = 1
			AND a.ExpireDate <= GETDATE()
			AND EXISTS (
				SELECT * FROM Auction.Bids AS b WHERE b.AuctionID = a.AuctionID
			);

		-- Update expired auctions with no bids: set the auction status to 'Expired'
		UPDATE a
		SET a.AuctionStatusID = 4
		FROM Auction.Auctions AS a
		WHERE a.AuctionStatusID = 1
			AND a.ExpireDate <= GETDATE()
			AND NOT EXISTS (
				SELECT * FROM Auction.Bids AS b WHERE b.AuctionID = a.AuctionID
			);

		COMMIT TRANSACTION;

		PRINT 'Auction status updated successfully'

	END TRY
	BEGIN CATCH
		IF XACT_STATE() <> 0
			ROLLBACK TRANSACTION;
		THROW
	END CATCH;
END;
GO