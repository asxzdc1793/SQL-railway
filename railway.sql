-- ============================================================
-- 台鐵票價計算系統 (基隆-新竹 縱貫線北段)
-- 票價規則生效日：114年6月23日
-- ============================================================

-- ------------------------------------------------------------
-- 1. 車種
-- ------------------------------------------------------------
CREATE TABLE train_types (
    type_id   INT PRIMARY KEY,
    type_name NVARCHAR(10) NOT NULL
);

INSERT INTO train_types VALUES
(1, N'區間車'),
(2, N'莒光號'),
(3, N'自強號');


-- ------------------------------------------------------------
-- 2. 費率表（累進級距，每公里）
-- ------------------------------------------------------------
CREATE TABLE fare_rates (
    type_id     INT           NOT NULL,
    tier        INT           NOT NULL,   -- 1~5
    km_from     DECIMAL(7,1)  NOT NULL,   -- 級距起點（含）
    km_to       DECIMAL(7,1)  NOT NULL,   -- 級距終點（不含，最後一段用 9999）
    rate_per_km DECIMAL(5,2)  NOT NULL,
    PRIMARY KEY (type_id, tier),
    FOREIGN KEY (type_id) REFERENCES train_types(type_id)
);

INSERT INTO fare_rates VALUES
-- 區間車
(1, 1,    0.0,   50.0, 2.18),
(1, 2,   50.0,  100.0, 1.92),
(1, 3,  100.0,  200.0, 1.81),
(1, 4,  200.0,  300.0, 1.53),
(1, 5,  300.0, 9999.0, 1.42),
-- 莒光號
(2, 1,    0.0,   50.0, 2.61),
(2, 2,   50.0,  100.0, 2.30),
(2, 3,  100.0,  200.0, 2.17),
(2, 4,  200.0,  300.0, 1.83),
(2, 5,  300.0, 9999.0, 1.70),
-- 自強號
(3, 1,    0.0,   50.0, 3.39),
(3, 2,   50.0,  100.0, 2.98),
(3, 3,  100.0,  200.0, 2.81),
(3, 4,  200.0,  300.0, 2.37),
(3, 5,  300.0, 9999.0, 2.20);


-- ------------------------------------------------------------
-- 3. 車站（距基隆累計里程，請填入台鐵官方數值）
-- ------------------------------------------------------------
CREATE TABLE stations (
    station_id      INT IDENTITY(1,1) PRIMARY KEY,
    sequence_no     INT           NOT NULL,  -- 站序（由基隆起）
    station_name    NVARCHAR(10)  NOT NULL,
    km_from_keelung DECIMAL(5,1)  NOT NULL
);

INSERT INTO stations (sequence_no, station_name, km_from_keelung) VALUES
( 1, N'基隆',   0.0),
( 2, N'三坑',   1.3),
( 3, N'八堵',   3.7),
( 4, N'七堵',   6.0),
( 5, N'百福',   8.7),
( 6, N'五堵',  11.7),
( 7, N'汐止',  13.1),
( 8, N'汐科',  14.6),
( 9, N'南港',  19.1),
(10, N'松山',  21.9),
(11, N'台北',  28.3),
(12, N'萬華',  31.1),
(13, N'板橋',  35.5),
(14, N'浮洲',  38.0),
(15, N'樹林',  40.9),
(16, N'南樹林', 42.9),
(17, N'山佳',  44.8),
(18, N'鶯歌',  49.2),
(19, N'桃園',  57.4),
(20, N'內壢',  63.3),
(21, N'中壢',  67.3),
(22, N'埔心',  73.1),
(23, N'楊梅',  77.1),
(24, N'富岡',  83.9),
(25, N'新富',  85.6),
(26, N'北湖',  87.1),
(27, N'湖口',  89.6),
(28, N'新豐',  95.8),
(29, N'竹北', 100.6),
(30, N'北新竹', 105.0),
(31, N'新竹', 106.4);


-- ------------------------------------------------------------
-- 4. 票價計算 Function
GO
--    用法：SELECT dbo.fn_fare(起站id, 迄站id, 車種id)
-- ------------------------------------------------------------
CREATE FUNCTION dbo.fn_fare (
    @from_id INT,
    @to_id   INT,
    @type_id INT
)
RETURNS INT
AS
BEGIN
    DECLARE @dist DECIMAL(6,1);
    DECLARE @fare DECIMAL(10,4);

    -- 計算兩站間距離
    SELECT @dist = ABS(a.km_from_keelung - b.km_from_keelung)
    FROM stations a
    CROSS JOIN stations b
    WHERE a.station_id = @from_id
      AND b.station_id = @to_id;

    -- 最低計費 10 公里
    IF @dist < 10 SET @dist = 10;

    -- 累進計算（各級距內的里程 × 該級距費率加總）
    SELECT @fare = SUM(
        (CASE WHEN km_to > @dist THEN @dist ELSE km_to END - km_from)
        * rate_per_km
    )
    FROM fare_rates
    WHERE type_id = @type_id
      AND km_from < @dist;

    RETURN CEILING(@fare);
END;
GO


-- ------------------------------------------------------------
-- 5. 票種
-- ------------------------------------------------------------
CREATE TABLE ticket_types (
    ticket_type_id INT PRIMARY KEY,
    ticket_name    NVARCHAR(20) NOT NULL,
    discount_rate  DECIMAL(4,3) NOT NULL   -- 1.0=全票, 0.5=半票
);

INSERT INTO ticket_types VALUES
(1, N'全票',       1.000),
(2, N'孩童票',     0.500),   -- 規則3：成人票半數，四捨五入
(3, N'敬老票',     0.500),   -- 規則4：65歲以上本國籍
(4, N'身心障礙票', 0.500);   -- 規則4：持證者

GO

-- ------------------------------------------------------------
-- 6. 含票種的票價計算
--    全票：CEILING(累進計算結果)
--    半票：ROUND(全票 × 0.5, 0)（四捨五入，規則3/4）
--    規則7：減價票不足起碼票價時按起碼票價計收（10km）
--    用法：SELECT dbo.fn_fare_ticket(起站id, 迄站id, 車種id, 票種id)
-- ------------------------------------------------------------
CREATE FUNCTION dbo.fn_fare_ticket (
    @from_id        INT,
    @to_id          INT,
    @type_id        INT,
    @ticket_type_id INT
)
RETURNS INT
AS
BEGIN
    DECLARE @adult_fare INT;
    DECLARE @discount   DECIMAL(4,3);
    DECLARE @result     INT;

    SET @adult_fare = dbo.fn_fare(@from_id, @to_id, @type_id);

    SELECT @discount = discount_rate
    FROM ticket_types
    WHERE ticket_type_id = @ticket_type_id;

    SET @result = CASE
        WHEN @discount = 1.000 THEN @adult_fare
        ELSE ROUND(@adult_fare * @discount, 0)
    END;

    -- 規則7：減價票不足起碼票價（10km全票）時，按起碼票價收
    DECLARE @min_fare INT;
    SET @min_fare = dbo.fn_fare(@from_id, @from_id, @type_id);  -- 同站=0km → 套10km最低

    -- 直接計算10km最低票價
    SELECT @min_fare = CEILING(10.0 * rate_per_km)
    FROM fare_rates
    WHERE type_id = @type_id AND tier = 1;

    IF @result < @min_fare SET @result = @min_fare;

    RETURN @result;
END;
GO


-- ------------------------------------------------------------
-- 7. 完整票價表（所有站對，465筆）
-- ------------------------------------------------------------
SELECT
    a.sequence_no                                    AS 起站序,
    a.station_name                                   AS 起站,
    b.sequence_no                                    AS 迄站序,
    b.station_name                                   AS 迄站,
    b.km_from_keelung - a.km_from_keelung            AS 里程km,
    dbo.fn_fare_ticket(a.station_id, b.station_id, 1, 1) AS 區間_全票,
    dbo.fn_fare_ticket(a.station_id, b.station_id, 1, 2) AS 區間_半票,
    dbo.fn_fare_ticket(a.station_id, b.station_id, 2, 1) AS 莒光_全票,
    dbo.fn_fare_ticket(a.station_id, b.station_id, 2, 2) AS 莒光_半票,
    dbo.fn_fare_ticket(a.station_id, b.station_id, 3, 1) AS 自強_全票,
    dbo.fn_fare_ticket(a.station_id, b.station_id, 3, 2) AS 自強_半票
FROM stations a
JOIN stations b ON b.sequence_no > a.sequence_no
ORDER BY a.sequence_no, b.sequence_no;

-- 快速驗算已知票價（對照台鐵試算）
-- 基隆(1)→新竹(31) 區間全票 → 217
-- 台北(11)→新竹(31) 區間全票 → 163
