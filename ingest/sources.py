"""ONS open-data sources used by the project.

All files live in the public bucket behind dados.ons.org.br. No credentials needed.
"""

from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from dataclasses import dataclass

import requests

BUCKET_URL = "https://ons-aws-prod-opendata.s3.amazonaws.com"
_S3_NS = {"s3": "http://s3.amazonaws.com/doc/2006-03-01/"}


@dataclass(frozen=True)
class Dataset:
    name: str  # folder in the bucket
    table: str  # target table in the raw schema
    monthly: bool  # one file per month (True) or a single snapshot file (False)
    file_regex: str  # regex on the file name; group "ym" = YYYY_MM for monthly files


DATASETS: dict[str, Dataset] = {
    "wind_plant_halfhour": Dataset(
        name="restricao_coff_eolica_detail_tm",
        table="wind_plant_halfhour",
        monthly=True,
        file_regex=r"RESTRICAO_COFF_EOLICA_DETAIL_(?P<ym>\d{4}_\d{2})\.parquet$",
    ),
    "wind_complex_halfhour": Dataset(
        name="restricao_coff_eolica_tm",
        table="wind_complex_halfhour",
        monthly=True,
        file_regex=r"RESTRICAO_COFF_EOLICA_(?P<ym>\d{4}_\d{2})\.parquet$",
    ),
    "generation_capacity": Dataset(
        name="capacidade-geracao",
        table="generation_capacity",
        monthly=False,
        file_regex=r"CAPACIDADE_GERACAO\.parquet$",
    ),
}


@dataclass(frozen=True)
class RemoteFile:
    key: str
    etag: str
    size: int
    month: str | None  # "YYYY-MM" for monthly files, None for snapshots

    @property
    def url(self) -> str:
        return f"{BUCKET_URL}/{self.key}"

    @property
    def filename(self) -> str:
        return self.key.rsplit("/", 1)[-1]


def list_files(dataset: Dataset, session: requests.Session | None = None) -> list[RemoteFile]:
    """List the Parquet files of a dataset using the S3 ListObjectsV2 API."""
    http = session or requests.Session()
    pattern = re.compile(dataset.file_regex)
    files: list[RemoteFile] = []
    token: str | None = None
    while True:
        params = {"list-type": "2", "prefix": f"dataset/{dataset.name}/"}
        if token:
            params["continuation-token"] = token
        resp = http.get(BUCKET_URL + "/", params=params, timeout=60)
        resp.raise_for_status()
        root = ET.fromstring(resp.content)
        for item in root.findall("s3:Contents", _S3_NS):
            key = item.findtext("s3:Key", namespaces=_S3_NS) or ""
            match = pattern.search(key.rsplit("/", 1)[-1])
            if not match:
                continue
            month = match.group("ym").replace("_", "-") if dataset.monthly else None
            files.append(
                RemoteFile(
                    key=key,
                    etag=(item.findtext("s3:ETag", namespaces=_S3_NS) or "").strip('"'),
                    size=int(item.findtext("s3:Size", namespaces=_S3_NS) or 0),
                    month=month,
                )
            )
        if root.findtext("s3:IsTruncated", namespaces=_S3_NS) == "true":
            token = root.findtext("s3:NextContinuationToken", namespaces=_S3_NS)
        else:
            break
    return sorted(files, key=lambda f: (f.month or "", f.key))
