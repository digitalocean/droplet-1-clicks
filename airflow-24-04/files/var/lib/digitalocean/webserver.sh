#!/bin/bash
source /home/airflow/airflow-project/airflow-env/bin/activate
export AIRFLOW_HOME=/home/airflow/airflow
airflow api-server -p 8080
