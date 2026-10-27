WITH
dwh_delta AS ( 
    -- Шаг 1: Формируем дельту изменений для заказчиков
    SELECT     
            dcs.customer_id AS customer_id,
            dcs.customer_name AS customer_name,
            dcs.customer_address AS customer_address,
            dcs.customer_birthday AS customer_birthday,
            dcs.customer_email AS customer_email,
            dc.craftsman_id AS craftsman_id, -- нужен для расчета самого популярного мастера
            fo.order_id AS order_id,
            dp.product_id AS product_id,
            dp.product_price AS product_price,
            dp.product_type AS product_type,
            fo.order_completion_date - fo.order_created_date AS diff_order_date, 
            fo.order_status AS order_status,
            TO_CHAR(fo.order_created_date, 'yyyy-mm') AS report_period,
            crd.customer_id AS exist_customer_id,
            dcs.load_dttm AS customers_load_dttm,
            dc.load_dttm AS craftsman_load_dttm,
            dp.load_dttm AS products_load_dttm,
            fo.load_dttm AS orders_load_dttm
            FROM dwh.f_order fo 
                INNER JOIN dwh.d_customer dcs ON fo.customer_id = dcs.customer_id 
                INNER JOIN dwh.d_craftsman dc ON fo.craftsman_id = dc.craftsman_id 
                INNER JOIN dwh.d_product dp ON fo.product_id = dp.product_id 
                LEFT JOIN dwh.customer_report_datamart crd ON dcs.customer_id = crd.customer_id
                    WHERE (fo.load_dttm > (SELECT COALESCE(MAX(load_dttm),'1900-01-01') FROM dwh.load_dates_customer_report_datamart)) OR
                            (dcs.load_dttm > (SELECT COALESCE(MAX(load_dttm),'1900-01-01') FROM dwh.load_dates_customer_report_datamart)) OR
                            (dc.load_dttm > (SELECT COALESCE(MAX(load_dttm),'1900-01-01') FROM dwh.load_dates_customer_report_datamart)) OR
                            (dp.load_dttm > (SELECT COALESCE(MAX(load_dttm),'1900-01-01') FROM dwh.load_dates_customer_report_datamart))
),
dwh_update_delta AS ( 
    -- Шаг 2: Заказчики, по которым уже есть данные в витрине
    SELECT     
            dd.exist_customer_id AS customer_id
            FROM dwh_delta dd 
                WHERE dd.exist_customer_id IS NOT NULL        
),
dwh_delta_insert_result AS ( 
    -- Шаг 3: Расчёт для новых заказчиков
    SELECT  
            T2.customer_id AS customer_id,
            T2.customer_name AS customer_name,
            T2.customer_address AS customer_address,
            T2.customer_birthday AS customer_birthday,
            T2.customer_email AS customer_email,
            T2.customer_money AS customer_money,
            T2.platform_money AS platform_money,
            T2.count_order AS count_order,
            T2.avg_price_order AS avg_price_order,
            T2.median_time_order_completed AS median_time_order_completed,
            T3.product_type AS top_product_category,
            T4.top_craftsman_id AS top_craftsman_id,
            T2.count_order_created AS count_order_created,
            T2.count_order_in_progress AS count_order_in_progress,
            T2.count_order_delivery AS count_order_delivery,
            T2.count_order_done AS count_order_done,
            T2.count_order_not_done AS count_order_not_done,
            T2.report_period AS report_period 
            FROM (
                -- Основные агрегаты по заказчику
                SELECT 
                        T1.customer_id AS customer_id,
                        T1.customer_name AS customer_name,
                        T1.customer_address AS customer_address,
                        T1.customer_birthday AS customer_birthday,
                        T1.customer_email AS customer_email,
                        SUM(T1.product_price) AS customer_money,
                        SUM(T1.product_price) * 0.1 AS platform_money,
                        COUNT(order_id) AS count_order,
                        AVG(T1.product_price) AS avg_price_order,
                        PERCENTILE_CONT(0.5) WITHIN GROUP(ORDER BY diff_order_date) AS median_time_order_completed,
                        SUM(CASE WHEN T1.order_status = 'created' THEN 1 ELSE 0 END) AS count_order_created,
                        SUM(CASE WHEN T1.order_status = 'in progress' THEN 1 ELSE 0 END) AS count_order_in_progress, 
                        SUM(CASE WHEN T1.order_status = 'delivery' THEN 1 ELSE 0 END) AS count_order_delivery, 
                        SUM(CASE WHEN T1.order_status = 'done' THEN 1 ELSE 0 END) AS count_order_done, 
                        SUM(CASE WHEN T1.order_status != 'done' THEN 1 ELSE 0 END) AS count_order_not_done,
                        T1.report_period AS report_period
                        FROM dwh_delta AS T1
                            WHERE T1.exist_customer_id IS NULL
                                GROUP BY T1.customer_id, T1.customer_name, T1.customer_address, T1.customer_birthday, T1.customer_email, T1.report_period
            ) AS T2 
            -- Присоединяем самую популярную категорию
            INNER JOIN (
                SELECT customer_id, product_type
                FROM (
                    SELECT customer_id, product_type, 
                           ROW_NUMBER() OVER(PARTITION BY customer_id ORDER BY COUNT(product_id) DESC) as rn
                    FROM dwh_delta 
                    WHERE exist_customer_id IS NULL
                    GROUP BY customer_id, product_type
                ) sub WHERE rn = 1
            ) AS T3 ON T2.customer_id = T3.customer_id
            -- Присоединяем самого популярного мастера
            INNER JOIN (
                SELECT customer_id, craftsman_id AS top_craftsman_id
                FROM (
                    SELECT customer_id, craftsman_id, 
                           ROW_NUMBER() OVER(PARTITION BY customer_id ORDER BY COUNT(order_id) DESC) as rn
                    FROM dwh_delta 
                    WHERE exist_customer_id IS NULL
                    GROUP BY customer_id, craftsman_id
                ) sub WHERE rn = 1
            ) AS T4 ON T2.customer_id = T4.customer_id
),
dwh_delta_update_result AS ( 
    -- Шаг 4: Перерасчёт для существующих заказчиков
    SELECT 
            T2.customer_id AS customer_id,
            T2.customer_name AS customer_name,
            T2.customer_address AS customer_address,
            T2.customer_birthday AS customer_birthday,
            T2.customer_email AS customer_email,
            T2.customer_money AS customer_money,
            T2.platform_money AS platform_money,
            T2.count_order AS count_order,
            T2.avg_price_order AS avg_price_order,
            T2.median_time_order_completed AS median_time_order_completed,
            T3.product_type AS top_product_category,
            T4.top_craftsman_id AS top_craftsman_id,
            T2.count_order_created AS count_order_created,
            T2.count_order_in_progress AS count_order_in_progress,
            T2.count_order_delivery AS count_order_delivery, 
            T2.count_order_done AS count_order_done, 
            T2.count_order_not_done AS count_order_not_done,
            T2.report_period AS report_period 
            FROM (
                -- Берем все заказы заказчика из DWH (включая старые)
                SELECT 
                        T1.customer_id AS customer_id,
                        T1.customer_name AS customer_name,
                        T1.customer_address AS customer_address,
                        T1.customer_birthday AS customer_birthday,
                        T1.customer_email AS customer_email,
                        SUM(T1.product_price) AS customer_money,
                        SUM(T1.product_price) * 0.1 AS platform_money,
                        COUNT(order_id) AS count_order,
                        AVG(T1.product_price) AS avg_price_order,
                        PERCENTILE_CONT(0.5) WITHIN GROUP(ORDER BY diff_order_date) AS median_time_order_completed,
                        SUM(CASE WHEN T1.order_status = 'created' THEN 1 ELSE 0 END) AS count_order_created, 
                        SUM(CASE WHEN T1.order_status = 'in progress' THEN 1 ELSE 0 END) AS count_order_in_progress, 
                        SUM(CASE WHEN T1.order_status = 'delivery' THEN 1 ELSE 0 END) AS count_order_delivery, 
                        SUM(CASE WHEN T1.order_status = 'done' THEN 1 ELSE 0 END) AS count_order_done, 
                        SUM(CASE WHEN T1.order_status != 'done' THEN 1 ELSE 0 END) AS count_order_not_done,
                        T1.report_period AS report_period
                        FROM (
                            SELECT 
                                    dcs.customer_id AS customer_id,
                                    dcs.customer_name AS customer_name,
                                    dcs.customer_address AS customer_address,
                                    dcs.customer_birthday AS customer_birthday,
                                    dcs.customer_email AS customer_email,
                                    dc.craftsman_id AS craftsman_id,
                                    fo.order_id AS order_id,
                                    dp.product_price AS product_price,
                                    dp.product_type AS product_type,
                                    fo.order_completion_date - fo.order_created_date AS diff_order_date,
                                    fo.order_status AS order_status, 
                                    TO_CHAR(fo.order_created_date, 'yyyy-mm') AS report_period
                                    FROM dwh.f_order fo 
                                        INNER JOIN dwh.d_customer dcs ON fo.customer_id = dcs.customer_id 
                                        INNER JOIN dwh.d_craftsman dc ON fo.craftsman_id = dc.craftsman_id
                                        INNER JOIN dwh.d_product dp ON fo.product_id = dp.product_id
                                        INNER JOIN dwh_update_delta ud ON fo.customer_id = ud.customer_id
                        ) AS T1
                            GROUP BY T1.customer_id, T1.customer_name, T1.customer_address, T1.customer_birthday, T1.customer_email, T1.report_period
            ) AS T2 
            -- Присоединяем самую популярную категорию
            INNER JOIN (
                SELECT customer_id, product_type
                FROM (
                    SELECT customer_id, product_type, 
                           ROW_NUMBER() OVER(PARTITION BY customer_id ORDER BY COUNT(product_id) DESC) as rn
                    FROM dwh_delta 
                    WHERE exist_customer_id IS NOT NULL
                    GROUP BY customer_id, product_type
                ) sub WHERE rn = 1
            ) AS T3 ON T2.customer_id = T3.customer_id
            -- Присоединяем самого популярного мастера
            INNER JOIN (
                SELECT customer_id, craftsman_id AS top_craftsman_id
                FROM (
                    SELECT customer_id, craftsman_id, 
                           ROW_NUMBER() OVER(PARTITION BY customer_id ORDER BY COUNT(order_id) DESC) as rn
                    FROM dwh_delta 
                    WHERE exist_customer_id IS NOT NULL
                    GROUP BY customer_id, craftsman_id
                ) sub WHERE rn = 1
            ) AS T4 ON T2.customer_id = T4.customer_id
),
insert_delta AS ( 
    -- Шаг 5: INSERT новых данных
    INSERT INTO dwh.customer_report_datamart (
        customer_id, customer_name, customer_address, customer_birthday, customer_email, 
        customer_money, platform_money, count_order, avg_price_order, 
        median_time_order_completed, top_product_category, top_craftsman_id, 
        count_order_created, count_order_in_progress, count_order_delivery, 
        count_order_done, count_order_not_done, report_period
    ) SELECT 
        customer_id, customer_name, customer_address, customer_birthday, customer_email, 
        customer_money, platform_money, count_order, avg_price_order, 
        median_time_order_completed, top_product_category, top_craftsman_id, 
        count_order_created, count_order_in_progress, count_order_delivery, 
        count_order_done, count_order_not_done, report_period 
    FROM dwh_delta_insert_result
),
update_delta AS ( 
    -- Шаг 6: UPDATE существующих данных
    UPDATE dwh.customer_report_datamart SET
        customer_name = updates.customer_name, 
        customer_address = updates.customer_address, 
        customer_birthday = updates.customer_birthday, 
        customer_email = updates.customer_email, 
        customer_money = updates.customer_money, 
        platform_money = updates.platform_money, 
        count_order = updates.count_order, 
        avg_price_order = updates.avg_price_order, 
        median_time_order_completed = updates.median_time_order_completed, 
        top_product_category = updates.top_product_category, 
        top_craftsman_id = updates.top_craftsman_id,
        count_order_created = updates.count_order_created, 
        count_order_in_progress = updates.count_order_in_progress, 
        count_order_delivery = updates.count_order_delivery, 
        count_order_done = updates.count_order_done,
        count_order_not_done = updates.count_order_not_done
    FROM (
        SELECT 
            customer_id, customer_name, customer_address, customer_birthday, customer_email, 
            customer_money, platform_money, count_order, avg_price_order, 
            median_time_order_completed, top_product_category, top_craftsman_id, 
            count_order_created, count_order_in_progress, count_order_delivery, 
            count_order_done, count_order_not_done, report_period 
        FROM dwh_delta_update_result
    ) AS updates
    WHERE dwh.customer_report_datamart.customer_id = updates.customer_id
      AND dwh.customer_report_datamart.report_period = updates.report_period -- фиксируем конкретный период!
),
insert_load_date AS ( 
    -- Шаг 7: Обновляем дату загрузки
    INSERT INTO dwh.load_dates_customer_report_datamart (load_dttm)
    SELECT GREATEST(
        COALESCE(MAX(customers_load_dttm), NOW()), 
        COALESCE(MAX(craftsman_load_dttm), NOW()), 
        COALESCE(MAX(products_load_dttm), NOW())
    ) 
    FROM dwh_delta
)
SELECT 'increment datamart';