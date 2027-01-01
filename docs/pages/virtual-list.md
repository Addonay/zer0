title: Virtual list
summary: Any number of rows. Only the ones in sight are built.
---
{{demo virtual_list 340}}

Rows are one height for all, a height for each (`heights`), or as high as what is in them (`measured`). Give a row a key when rows can move.

`window.scrollToRow` goes to a row, wherever it is. With `follow_end`, a list that is at its end stays there as rows are added, as in a chat.

## Options

{{options ListOptions}}

## In two directions

`cells` does the same for rows and columns, for a spreadsheet.

{{options CellsOptions}}
