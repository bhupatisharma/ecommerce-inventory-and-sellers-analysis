# Commerce Operations Intelligence

SQL + Python analysis of marketplace seller reliability and retail demand/stockout exposure.

## Projects

| Analysis | Dataset | Main question |
|---|---|---|
| Seller reliability | [Olist Brazilian E-Commerce](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) | Which sellers need operational attention? |
| Demand and stockout exposure | [FreshRetailNet-50K](https://huggingface.co/datasets/Dingdong-Inc/FreshRetailNet-50K) | Which products and stores deserve closer monitoring? |

The datasets are independent and are analyzed separately.

**Tools:** PostgreSQL, SQL, Python, Pandas, NumPy, Matplotlib, Jupyter Notebook

---

## 1. Seller Reliability Analysis

I analyzed 99,441 marketplace orders associated with 3,095 sellers. The analysis counts distinct orders, then separates order-level, item-level and seller-level measures so that multi-item orders are not counted repeatedly.

### Business questions

1. Which sellers handle the most distinct orders?
2. Which sellers have the highest late-delivery rates?
3. Which sellers have the highest cancellation rates?
4. Which sellers have the best and worst review scores?
5. Which sellers show consistently poor delivery performance?
6. Is delivery delay related to review score?
7. Which product categories have the most late deliveries?
8. How did delivery performance change over time?
9. Are high-volume sellers more reliable?
10. Which sellers should be reviewed first?

### Metric logic

- **Late delivery:** actual delivery date is later than the estimated delivery date.
- **Late delivery rate:** late delivered orders / eligible delivered orders.
- **Cancellation rate:** canceled distinct orders / distinct orders for the seller.
- **Review score:** average available order review score. Repeated reviews for one order are averaged at order grain.
- Seller rankings with fewer than 30 eligible deliveries or 30 total orders are marked as limited evidence.

The 75th percentile late-delivery rate among sellers with at least 30 eligible deliveries was 10.47%. I used that observed value, not an industry benchmark, as the high-risk segment threshold.

### Findings

- Marketplace late-delivery rate: **8.11%**.
- Cancellation rate: **0.63%**.
- Average review score: **4.09**.
- The largest seller handled **1,854 distinct orders**.
- Sellers with at least 30 eligible deliveries showed a negative correlation of **-0.276** between delivery delay and review score.
- The highest late-delivery categories in the observed data were furniture/mattress/upholstery (**13.51%**), audio (**12.93%**) and fashion underwear/beach (**12.82%**).

### Charts

| Chart | Image |
|---|---|
| Top sellers by order volume | [![Top sellers](images/seller/top_sellers_by_volume.png)](images/seller/top_sellers_by_volume.png) |
| Late delivery by category | [![Category late delivery](images/seller/category_late_delivery.png)](images/seller/category_late_delivery.png) |
| Delivery performance trend | [![Monthly trend](images/seller/monthly_late_delivery.png)](images/seller/monthly_late_delivery.png) |

---

## 2. Demand and Stockout Analysis

I analyzed the 90-day training period at store + product + date grain. The training and evaluation splits contain 4.5 million and 350,000 records respectively.

`sale_amount` is a globally normalized value. It is not units sold or revenue. `stock_hour6_22_cnt` is the stockout-hours count from 6:00 to 22:00. A day is treated as stockout-exposed only when this count is greater than zero.

### Business questions

1. Which products have the highest normalized demand?
2. Which products have the highest stockout exposure?
3. Which stores have the highest stockout-day percentages?
4. Which store-product combinations have repeated stockouts?
5. Does demand differ between weekdays and weekends?
6. How does demand vary by product category?
7. Is discounting associated with normalized demand?
8. Are holiday or activity periods associated with different demand?
9. Which store-products have unusually variable demand?
10. Which combinations should be monitored more closely?
11. Does stockout exposure change over time?
12. Are high-demand products also high-stockout products?

### Findings

- Weekend normalized demand averaged **1.1894**, compared with **0.9211** on weekdays.
- The highest-demand product was product **267**, with average normalized demand of **15.5551**.
- Product **643** had the highest observed stockout-day percentage: **100%**.
- Store **553** had the highest store-level stockout-day percentage: **88.89%**.
- The more-than-20%-discount band had average normalized demand of **1.5337**, compared with **0.8330** for no-discount periods.
- Holiday/activity observations averaged **1.1622** normalized demand versus **0.9037** when neither flag was set.
- Product demand and stockout exposure had a weak positive correlation of **0.080**.
- Training-data thresholds for monitoring were: 1.0544 average normalized demand, 52.22% stockout-day percentage and 0.6414 coefficient of variation.

These thresholds describe the observed training distribution. They are not proven inventory limits or predictions.

### Charts

| Chart | Image |
|---|---|
| Top products by normalized demand | [![Demand leaders](images/freshretail/top_products_demand.png)](images/freshretail/top_products_demand.png) |
| Top products by stockout exposure | [![Stockout leaders](images/freshretail/top_products_stockout.png)](images/freshretail/top_products_stockout.png) |
| Weekday vs weekend demand | [![Weekday weekend](images/freshretail/weekday_weekend.png)](images/freshretail/weekday_weekend.png) |
| Stockout trend | [![Stockout trend](images/freshretail/daily_stockout_trend.png)](images/freshretail/daily_stockout_trend.png) |
| Monitoring priority | [![Monitoring priority](images/freshretail/monitoring_priority.png)](images/freshretail/monitoring_priority.png) |

---

## Repository

```text
README.md
requirements.txt
sql/
  olist_analysis.sql
  freshretail_analysis.sql
notebooks/
  seller_reliability_analysis.ipynb
  demand_stockout_analysis.ipynb
images/
  seller/
  freshretail/
powerbi/
data/        # excluded from Git
```

## SQL files

- [Seller reliability SQL](sql/olist_analysis.sql)
- [Demand and stockout SQL](sql/freshretail_analysis.sql)

The SQL files contain the data-quality checks, joins, aggregations and answers to the business questions above.

## Notebooks

- [Seller reliability notebook](notebooks/seller_reliability_analysis.ipynb)
- [Demand and stockout notebook](notebooks/demand_stockout_analysis.ipynb)

## Limitations

- Missing Olist delivery timestamps are excluded only from eligible delivery calculations.
- Repeated review rows are averaged at order grain.
- FreshRetailNet stockout fields indicate annotated exposure, not physical inventory or reorder quantity.
- The analysis shows observed associations; it does not establish causation.

## Reproduce

```bash
python3 -m pip install --user -r requirements.txt
```

Download the datasets:

- [Olist dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)
- [FreshRetailNet-50K](https://huggingface.co/datasets/Dingdong-Inc/FreshRetailNet-50K)
