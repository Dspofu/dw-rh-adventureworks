FROM apache/airflow:3.4.0-python3.12

# Provedor do SQL Server (origem OLTP). O provedor do PostgreSQL já vem na imagem oficial.
COPY requirements.txt /requirements.txt
RUN pip install --no-cache-dir "apache-airflow==3.4.0" -r /requirements.txt
