import importlib.util
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile, ZIP_DEFLATED
import re
import openpyxl
import pandas as pd

spec = importlib.util.spec_from_file_location("fm_inputs", Path(__file__).resolve().parents[1] / "scripts/prepare_fama_macbeth_inputs.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class FamaMacBethInputTests(unittest.TestCase):
    def test_incorrect_excel_dimensions_do_not_truncate_controls(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "controls.xlsx"
            workbook = openpyxl.Workbook()
            sheet = workbook.active
            sheet.append(["Month", "Stkcd", "BETA"])
            sheet.append(["2022-04-01", "688001", 0.8])
            sheet.append(["2022-05-01", "688001", 0.9])
            workbook.save(path)
            with ZipFile(path) as z:
                entries = {name: z.read(name) for name in z.namelist()}
            entries["xl/worksheets/sheet1.xml"] = re.sub(
                rb'<dimension ref="[^"]+"', b'<dimension ref="A1:A1"', entries["xl/worksheets/sheet1.xml"])
            with ZipFile(path, "w", ZIP_DEFLATED) as z:
                for name, data in entries.items(): z.writestr(name, data)
            frame = module.read_sheet(path)
            self.assertEqual(frame.shape, (2, 3))
            self.assertEqual(frame.BETA.tolist(), [0.8, 0.9])
            module.check_keys(frame)

    def test_reject_duplicate_keys_and_non_month_start(self):
        duplicate = pd.DataFrame({"Month": ["2022-04-01"] * 2, "Stkcd": ["688001"] * 2})
        with self.assertRaises(ValueError): module.check_keys(duplicate)
        invalid = pd.DataFrame({"Month": ["2022-04-02"], "Stkcd": ["688001"]})
        with self.assertRaises(ValueError): module.check_keys(invalid)

if __name__ == "__main__": unittest.main()
