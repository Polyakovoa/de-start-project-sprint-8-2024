-- Заполнение таблицы фактов f_order новыми данными
MERGE INTO dwh.f_order AS d
USING (
    SELECT 
        dc.craftsman_id AS craftsman_id,
        dp.product_id AS product_id,
        dcust.customer_id AS customer_id,
        t1.order_created_date,
        t1.order_completion_date,
        t1.order_status
    FROM external_source.craft_products_orders t1
    -- Подтягиваем ID мастеров
    INNER JOIN dwh.d_craftsman dc 
        ON t1.craftsman_name = dc.craftsman_name AND t1.craftsman_email = dc.craftsman_email
    -- Подтягиваем ID товаров
    INNER JOIN dwh.d_product dp 
        ON t1.product_name = dp.product_name 
        AND t1.product_description = dp.product_description 
        AND t1.product_price = dp.product_price
    -- Соединяем с клиентами источника и подтягиваем ID клиентов из DWH
    INNER JOIN external_source.customers t2 
        ON t1.customer_id = t2.customer_id
    INNER JOIN dwh.d_customer dcust 
        ON t2.customer_name = dcust.customer_name AND t2.customer_email = dcust.customer_email
) AS t
ON  d.craftsman_id = t.craftsman_id 
AND d.product_id = t.product_id 
AND d.customer_id = t.customer_id 
AND d.order_created_date = t.order_created_date
WHEN MATCHED THEN
    UPDATE SET 
        order_completion_date = t.order_completion_date,
        order_status = t.order_status,
        load_dttm = current_timestamp
WHEN NOT MATCHED THEN
    INSERT (product_id, craftsman_id, customer_id, order_created_date, order_completion_date, order_status, load_dttm)
    VALUES (t.product_id, t.craftsman_id, t.customer_id, t.order_created_date, t.order_completion_date, t.order_status, current_timestamp);