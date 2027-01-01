Each line of the input is one change in a store. Items have names of small letters, and counts are whole numbers from 1 to 1000000. There are no empty lines and at most 1000 changes, but the input can be completely empty.

- `deliver ITEM N` adds N pieces to the stock of the item. An item that was never delivered has 0 pieces.
- `sell ITEM N` takes N pieces out. If there are fewer than N, the sale is refused, and nothing changes.
- `return ITEM N` brings back N pieces that were sold earlier, and adds them to the stock. It is refused if more pieces would then have been returned than sold, counting all sales and returns of this item that were not refused.

After all changes, print one line for each item that was delivered at least once, in alphabetical order: the name, the pieces in stock and the pieces sold minus those returned, separated by one space. Then print `refused R`, where R is the number of refused changes.
